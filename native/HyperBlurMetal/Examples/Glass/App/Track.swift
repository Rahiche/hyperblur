@_spi(Benchmark) import HyperBlurMetal
import MetalKit
import MetalPerformanceShaders

final class Studio {
  let device: MTLDevice
  let queue: MTLCommandQueue
  let filter: HyperBlur
  let city, alps: MTLTexture
  let scene, iris, truth: MTLComputePipelineState
  init(device: MTLDevice) throws {
    self.device = device
    guard let queue = device.makeCommandQueue(), let lib = device.makeDefaultLibrary() else {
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
    func kernel(_ name: String) throws -> MTLComputePipelineState {
      try device.makeComputePipelineState(function: lib.makeFunction(name: name)!)
    }
    scene = try kernel("timeline")
    iris = try kernel("iris")
    truth = try kernel("truth")
  }
}

struct Pose {
  let time: Float
  let iris: Bool
  var scene: Float = 0
  var center: Float? = nil
  var slope: Float? = nil
  var band: SIMD4<Float> {
    SIMD4(center ?? 0.49 + 0.16 * sin(time * 2.1), slope ?? 0.2 * cos(time * 1.7), 60, iris ? 1 : 0)
  }
}
final class Track {
  let format: Format
  let studio: Studio
  let plan: HyperBlur.VariablePlan
  let pyramid: MPSImageGaussianPyramid
  let source, mask, dest, quarter, eighth: MTLTexture
  let mps: [MPSImageGaussianBlur], low: [MTLTexture]
  let full: [MPSImageGaussianBlur]
  lazy var reference: [MTLTexture] = full.map { _ in
    Self.target(studio.device, format.width, format.height)
  }
  static func target(_ device: MTLDevice, _ w: Int, _ h: Int) -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    d.usage = [.shaderRead, .shaderWrite, .renderTarget]
    d.storageMode = .private
    return device.makeTexture(descriptor: d)!
  }
  init(_ studio: Studio, _ f: Format) throws {
    self.studio = studio
    self.format = f
    let dev = studio.device
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: f.width, height: f.height, mipmapped: true)
    d.mipmapLevelCount = 4
    d.storageMode = .private
    d.usage = [.shaderRead, .shaderWrite, .pixelFormatView]
    let src = dev.makeTexture(descriptor: d)!
    source = src
    func view(_ level: Int) -> MTLTexture {
      src.makeTextureView(
        pixelFormat: .bgra8Unorm, textureType: .type2D, levels: level..<(level + 1), slices: 0..<1)!
    }
    quarter = view(2)
    eighth = view(3)
    d.mipmapLevelCount = 1
    d.pixelFormat = .r8Unorm
    d.width = f.width / 4
    d.height = f.height / 4
    mask = dev.makeTexture(descriptor: d)!
    dest = Self.target(dev, f.width, f.height)
    plan = try studio.filter.variablePlan(width: f.width, height: f.height, strengths: f.sigmas)
    pyramid = MPSImageGaussianPyramid(device: dev)
    pyramid.edgeMode = .clamp
    low = f.sigmas.map { _ in Self.target(dev, f.width / 8, f.height / 8) }
    func gaussian(_ s: Float) -> MPSImageGaussianBlur {
      let g = MPSImageGaussianBlur(device: dev, sigma: s)
      g.edgeMode = .clamp
      return g
    }
    mps = f.sigmas.map { gaussian(sqrtf($0 * $0 - 21 - 64 / 6) / 8) }
    full = ([Float(2.3), 5] + f.sigmas).map(gaussian)
  }

  func generate(_ c: MTLCommandBuffer, _ pose: Pose) {
    let e = c.makeComputeCommandEncoder()!
    let t = pose.time
    var motion = SIMD4<Float>(sin(t * 1.3), cos(t * 1.3), sin(t * 1.6), pose.scene)
    e.setBytes(&motion, length: 16, index: 0)
    e.setComputePipelineState(studio.scene)
    e.setTexture(studio.city, index: 0)
    e.setTexture(studio.alps, index: 1)
    e.setTexture(source, index: 2)
    func dispatch(_ dst: MTLTexture) {
      e.dispatchThreads(
        MTLSize(width: dst.width, height: dst.height, depth: 1),
        threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
    }
    dispatch(source)
    if pose.iris {
      e.setComputePipelineState(studio.iris)
      e.setTexture(mask, index: 0)
      dispatch(mask)
    }
    e.endEncoding()
  }

  func render(
    _ c: MTLCommandBuffer, _ pose: Pose, _ method: Method, _ pass: MTLRenderPassDescriptor? = nil
  ) throws {
    let rp = pass ?? MTLRenderPassDescriptor()
    if pass == nil {
      rp.colorAttachments[0].texture = dest
      rp.colorAttachments[0].loadAction = .dontCare
      rp.colorAttachments[0].storeAction = .store
    }
    let guide: HyperBlur.FocusMask =
      pose.iris ? .texture(mask) : .band(center: pose.band.x, slope: pose.band.y)
    if method == .pyramid {
      var input = source
      guard pyramid.encode(commandBuffer: c, inPlaceTexture: &input, fallbackCopyAllocator: nil)
      else { throw HyperBlurError.encoder }
      for i in mps.indices {
        mps[i].encode(commandBuffer: c, sourceTexture: eighth, destinationTexture: low[i])
      }
      let layout: [SIMD2<Float>] =
        [SIMD2(1, 0), SIMD2(0.25, 0.375)]
        + Array(repeating: SIMD2(0.125, 0.4375), count: low.count + 1)
      try plan.composite(
        c, images: [source, quarter, eighth] + low, layout: layout, mask: guide, into: rp)
    } else if method == .full {
      for i in full.indices {
        full[i].encode(commandBuffer: c, sourceTexture: source, destinationTexture: reference[i])
      }
      try plan.composite(
        c, images: [source] + reference,
        layout: Array(repeating: SIMD2(1, 0), count: full.count + 1), mask: guide, into: rp)
    } else {
      let strategy: HyperBlur.VariablePlan.Strategy =
        method == .split ? .split : method == .dense ? .dense : method == .box ? .box : .fused
      try plan.process(c, from: source, mask: guide, into: rp, strategy: strategy)
    }
  }
}
