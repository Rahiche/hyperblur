import CoreImage
import HyperBlurMetal
import MetalKit
import MetalPerformanceShaders

final class Studio {
  let device: MTLDevice
  let queue: MTLCommandQueue
  let filter: HyperBlur
  let city, alps: MTLTexture
  let scene, focus, mask: MTLComputePipelineState
  let display: MTLRenderPipelineState
  lazy var ci = CIContext(
    mtlCommandQueue: queue,
    options: [
      .cacheIntermediates: false, .workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
      .workingFormat: CIFormat.RGBA8, .useSoftwareRenderer: false,
    ])
  init(_ device: MTLDevice) throws {
    self.device = device
    guard let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else {
      throw HyperBlurError.missingLibrary
    }
    self.queue = queue
    filter = try HyperBlur(device: device)
    let loader = MTKTextureLoader(device: device)
    func load(_ name: String) throws -> MTLTexture {
      try loader.newTexture(name: name, scaleFactor: 1, bundle: .main, options: [.SRGB: false])
    }
    city = try load("tokyo_neon")
    alps = try load("alpine_golden")
    func pipeline(_ name: String) throws -> MTLComputePipelineState {
      guard let f = library.makeFunction(name: name) else {
        throw HyperBlurError.missingShader(name)
      }
      return try device.makeComputePipelineState(function: f)
    }
    scene = try pipeline("timeline")
    focus = try pipeline("focus")
    mask = try pipeline("maskImage")
    let d = MTLRenderPipelineDescriptor()
    d.vertexFunction = library.makeFunction(name: "showVertex")
    d.fragmentFunction = library.makeFunction(name: "showFragment")
    d.colorAttachments[0].pixelFormat = .bgra8Unorm
    display = try device.makeRenderPipelineState(descriptor: d)
  }
}

final class Track {
  let format: Format
  let studio: Studio
  let source, result, mask: MTLTexture
  let plans: [HyperBlur.Plan]
  let mps, small: [MPSImageGaussianBlur]
  let full, low: [MTLTexture]
  let widths: [Float]
  let pyramid: MPSImageGaussianPyramid
  let pyr, mip2, mip3: MTLTexture
  let pyrLow: [MTLTexture]
  let pyrBlur: [MPSImageGaussianBlur]

  init(_ studio: Studio, _ f: Format) throws {
    format = f
    self.studio = studio
    func texture(_ w: Int, _ h: Int, _ pf: MTLPixelFormat = .bgra8Unorm) throws -> MTLTexture {
      let d = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: pf, width: w, height: h, mipmapped: false)
      d.storageMode = .private
      d.usage = [.shaderRead, .shaderWrite, .renderTarget]
      guard let t = studio.device.makeTexture(descriptor: d) else {
        throw HyperBlurError.allocation
      }
      return t
    }
    let desc = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: f.width, height: f.height, mipmapped: true)
    desc.mipmapLevelCount = 4
    desc.storageMode = .private
    desc.usage = [.shaderRead, .shaderWrite, .pixelFormatView]
    guard let pyramidInput = studio.device.makeTexture(descriptor: desc),
      let quarter = pyramidInput.makeTextureView(
        pixelFormat: .bgra8Unorm, textureType: .type2D, levels: 2..<3, slices: 0..<1),
      let eighth = pyramidInput.makeTextureView(
        pixelFormat: .bgra8Unorm, textureType: .type2D, levels: 3..<4, slices: 0..<1)
    else { throw HyperBlurError.allocation }
    pyr = pyramidInput
    mip2 = quarter
    mip3 = eighth
    pyramid = MPSImageGaussianPyramid(device: studio.device)
    pyramid.edgeMode = .clamp
    pyrLow = try f.sigmas.map { _ in try texture(eighth.width, eighth.height) }
    source = try texture(f.width, f.height)
    result = try texture(f.width, f.height)
    mask = try texture(f.width, f.height, .bgra8Unorm)
    widths = f.sigmas
    let stack = try f.sigmas.map {
      try studio.filter.plan(width: f.width, height: f.height, strength: $0)
    }
    plans = stack
    full = try f.sigmas.map { _ in try texture(f.width, f.height) }
    let a = stack[0].reducedSource
    low = try f.sigmas.map { _ in try texture(a.width, a.height, .rgba16Float) }
    func gaussian(_ sigma: Float) -> MPSImageGaussianBlur {
      let m = MPSImageGaussianBlur(device: studio.device, sigma: sigma)
      m.edgeMode = .clamp
      return m
    }
    mps = f.sigmas.map(gaussian)
    pyrBlur = f.sigmas.map { gaussian(sqrtf($0 * $0 - 21 - 64 / 6) / 8) }
    // Subtract the two reductions' variance and average bilinear reconstruction
    // variance (8^2 / 6) before converting to reduced-image pixels.
    small = f.sigmas.map { gaussian(sqrtf($0 * $0 - 14.75 - 64 / 6) / 8) }
  }

  func encode(
    _ cmd: MTLCommandBuffer, _ mode: Method, _ seconds: Double,
    _ center: Float? = nil, _ tilt: Float? = nil, _ calibration: Bool = false
  ) throws {
    let f = format
    let t = Float(seconds)
    let lead = plans[0]
    var params = [SIMD4<Float>](repeating: .zero, count: 13)
    params[0] = SIMD4(
      center ?? 0.49 + 0.16 * sin(t * 2.1), tilt ?? 0.20 * cos(t * 1.7), 60, Float(f.n + 3))
    // Sharp and two intermediate soft images use the same reconstruction
    // in every stack. The reductions include 4 and 2 guard cells per side.
    params[1] = SIMD4(0, 1, 0, 0)
    params[2] = SIMD4(2.3, 0.25, 4, 0)
    params[3] = SIMD4(5, 0.125, 2, 0)
    func dispatch(_ e: MTLComputeCommandEncoder) {
      e.dispatchThreadgroups(
        MTLSize(width: f.width / 16, height: f.height / 8, depth: 1),
        threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
    }
    guard let e = cmd.makeComputeCommandEncoder() else { throw HyperBlurError.encoder }
    var pose = SIMD4<Float>(sin(t * 1.3), cos(t * 1.3), sin(t * 1.6), calibration ? 1 : 0)
    e.setComputePipelineState(studio.scene)
    e.setTexture(studio.city, index: 0)
    e.setTexture(studio.alps, index: 1)
    e.setTexture(mode == .pyramid ? pyr : source, index: 2)
    e.setBytes(&pose, length: 16, index: 0)
    dispatch(e)
    if mode == .core {
      e.setComputePipelineState(studio.mask)
      e.setTexture(mask, index: 0)
      params.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
      dispatch(e)
      e.endEncoding()
      let options: [CIImageOption: Any] = [.colorSpace: NSNull()]
      guard let image = CIImage(mtlTexture: source, options: options),
        let guide = CIImage(mtlTexture: mask, options: options)
      else { throw HyperBlurError.incompatibleTexture }
      let out = image.clampedToExtent().applyingFilter(
        "CIMaskedVariableBlur",
        parameters: [
          "inputMask": guide, "inputRadius": 60.0,
        ]
      ).cropped(to: image.extent)
      studio.ci.render(
        out, to: result, commandBuffer: cmd, bounds: image.extent,
        colorSpace: CGColorSpaceCreateDeviceRGB())
      return
    }
    if mode != .pyramid { lead.prepare(e, from: source) }
    if mode == .grid {
      for plan in plans { plan.buildField(e, from: lead.reducedSource) }
    }
    e.endEncoding()
    var textures = [source, lead.quarterSource, lead.reducedSource]
    if mode == .pyramid {
      var input: MTLTexture = pyr
      guard pyramid.encode(commandBuffer: cmd, inPlaceTexture: &input, fallbackCopyAllocator: nil)
      else {
        throw HyperBlurError.encoder
      }
      textures = [pyr, mip2, mip3]
      params[2].z = 0.375
      params[3].z = 0.4375
    }
    for i in plans.indices {
      var scale: Float = 1
      var shift: Float = 0
      switch mode {
      case .stock:
        try plans[i].encode(cmd, from: source, to: full[i])
        textures.append(full[i])
      case .apple:
        mps[i].encode(commandBuffer: cmd, sourceTexture: source, destinationTexture: full[i])
        textures.append(full[i])
      case .grid:
        scale = plans[i].fieldScale
        shift = 0.5
        textures.append(plans[i].field)
      case .reduced:
        small[i].encode(
          commandBuffer: cmd, sourceTexture: lead.reducedSource, destinationTexture: low[i])
        scale = 0.125
        shift = 2
        textures.append(low[i])
      case .pyramid:
        pyrBlur[i].encode(commandBuffer: cmd, sourceTexture: mip3, destinationTexture: pyrLow[i])
        scale = 0.125
        shift = 0.4375
        textures.append(pyrLow[i])
      case .core: preconditionFailure()
      }
      params[4 + i] = SIMD4(widths[i], scale, shift, 0)
    }
    guard let k = cmd.makeComputeCommandEncoder() else { throw HyperBlurError.encoder }
    k.setComputePipelineState(studio.focus)
    for i in 0..<12 { k.setTexture(i < textures.count ? textures[i] : source, index: i) }
    k.setTexture(result, index: 12)
    params.withUnsafeBytes { k.setBytes($0.baseAddress!, length: $0.count, index: 0) }
    dispatch(k)
    k.endEncoding()
  }

  func show(_ cmd: MTLCommandBuffer, _ pass: MTLRenderPassDescriptor) throws {
    guard let r = cmd.makeRenderCommandEncoder(descriptor: pass) else {
      throw HyperBlurError.encoder
    }
    r.setRenderPipelineState(studio.display)
    r.setFragmentTexture(result, index: 0)
    r.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    r.endEncoding()
  }
}

func verify(_ studio: Studio, _ folder: URL, one: Format? = nil) throws {
  var lines = [String]()
  let configs =
    one.map { [$0] } ?? [
      Format(width: 2560, n: 6), Format(width: 3840, n: 3), Format(width: 3200, n: 4),
      Format(width: 2560, n: 5), Format(width: 2560, n: 7), Format(width: 3840, n: 4),
    ]
  for f in configs {
    if ProcessInfo.processInfo.environment["QUICK"] != nil && f != configs[0] { continue }
    let track = try Track(studio, f)
    let w = f.width
    let h = f.height
    let buf = studio.device.makeBuffer(length: w * h * 4, options: .storageModeShared)!
    var reference = [UInt8]()
    var methods = Method.allCases.filter { $0 != .apple }
    methods.insert(.apple, at: 0)
    for method in methods {
      for step in [true, false] {
        let cmd = studio.queue.makeCommandBuffer()!
        try track.encode(cmd, method, 0.1, 0.5, 0, step)
        let copy = cmd.makeBlitCommandEncoder()!
        copy.copy(
          from: track.result, sourceSlice: 0, sourceLevel: 0,
          sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
          sourceSize: MTLSize(width: w, height: h, depth: 1), to: buf, destinationOffset: 0,
          destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
        copy.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        if let error = cmd.error { throw error }
        let bytes = buf.contents().assumingMemoryBound(to: UInt8.self)
        if step {
          func crossing(_ y: Int, _ threshold: Double) -> Double {
            var old = 0.0
            for x in (w / 2 - 300)..<(w / 2 + 300) {
              let value = Double(bytes[(y * w + x) * 4])
              if value >= threshold && value > old {
                return Double(x) + (threshold - old) / (value - old)
              }
              old = value
            }
            return -1
          }
          let widths = (0...10).map { j -> String in
            let y = h / 2 - j * h / 20
            return String(format: "%.2f", crossing(y, 229.5) - crossing(y, 25.5))
          }
          let line = "\(w),\(f.n),\(method.rawValue)," + widths.joined(separator: ",")
          print(line)
          lines.append(line)
        } else {
          #if os(iOS)
            // Sample every 17th pixel, including the outside blur and sharp band.
            var diff = 0
            var peak = 0
            var count = 0
            if method == .apple {
              reference = Array(UnsafeBufferPointer(start: bytes, count: w * h * 4))
            }
            for i in stride(from: 0, to: w * h, by: 17) {
              for c in 0..<3 {
                let a = i * 4 + c
                let d = abs(Int(bytes[a]) - Int(reference[a]))
                diff += d
                count += 1
                peak = max(peak, d)
              }
            }
            lines.append("rgb,\(method.rawValue),\(count),\(Double(diff)/Double(count)),\(peak)")
          #else
            let url = folder.appendingPathComponent("\(w)-\(f.n)-\(method.rawValue).png")
            let data = Data(bytes: bytes, count: w * h * 4)
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let image = CIImage(
              bitmapData: data, bytesPerRow: w * 4, size: CGSize(width: w, height: h),
              format: .BGRA8, colorSpace: space)
            try studio.ci.writePNGRepresentation(
              of: image, to: url, format: .RGBA8, colorSpace: space)
          #endif
        }
      }
    }
  }
  #if os(iOS)
    try Data((lines.joined(separator: "\n") + "\n").utf8).write(
      to: folder.appendingPathComponent("quality.csv"))
  #endif
}
#if os(macOS)
  /// Offline compositor throughput. Excludes screen presentation, image export and encoding.
  func offline(_ studio: Studio, _ url: URL) throws {
    var text = "width,levels,block,method,frames,duration_s,fps\n"
    for f in [
      Format(width: 2560, n: 6), Format(width: 3840, n: 3), Format(width: 3840, n: 4),
      Format(width: 3840, n: 6),
    ] {
      let track = try Track(studio, f)
      let order: [Method] = [.stock, .apple, .grid, .pyramid, .reduced, .core]
      for (block, m) in (order + order.reversed()).enumerated() {
        func run(_ count: Int) throws -> Double {
          let slots = DispatchSemaphore(value: 3)
          let start = CACurrentMediaTime()
          for i in 0..<count {
            try autoreleasepool {
              slots.wait()
              let c = studio.queue.makeCommandBuffer()!
              try track.encode(c, m, Double(i) / 120)
              c.addCompletedHandler { b in
                precondition(b.status == .completed)
                slots.signal()
              }
              c.commit()
            }
          }
          for _ in 0..<3 { slots.wait() }
          for _ in 0..<3 { slots.signal() }
          return CACurrentMediaTime() - start
        }
        _ = try run(16)
        let duration = try run(240)
        text += "\(f.width),\(f.n),\(block),\(m.rawValue),240,\(duration),\(240/duration)\n"
        try Data(text.utf8).write(to: url, options: .atomic)
      }
    }
  }
#endif
