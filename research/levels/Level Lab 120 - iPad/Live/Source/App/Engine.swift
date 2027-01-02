import MetalKit

enum LabError: Error {
  case setup(String)
  case command(String)
  case brokenClock, resource
}
final class Engine {
  let device: MTLDevice, queue: MTLCommandQueue, display: MTLRenderPipelineState
  let city, alps: MTLTexture
  let source, shrink, row, col, focus, precise, probe: MTLComputePipelineState
  let lookup: MTLBuffer
  let combine4, shared4, shared6, shared7, tiled: MTLComputePipelineState
  var storage: FieldStorage = .full
  let sharedFourCenter, sharedSixCenter, blendFourCenter, focusPreciseCenter, blendFourSampler, focusPreciseSampler: MTLComputePipelineState
  let coefficients: [Version: MTLBuffer]
  init(_ d: MTLDevice) throws {
    guard let q = d.makeCommandQueue(), let lib = d.makeDefaultLibrary() else {
      throw LabError.setup("Metal library")
    }
    device = d
    queue = q
    let loader = MTKTextureLoader(device: d)
    func photo(_ n: String) throws -> MTLTexture {
      try loader.newTexture(name: n, scaleFactor: 1, bundle: .main, options: [.SRGB: false])
    }
    city = try photo("tokyo_neon")
    alps = try photo("alpine_golden")
    func pipeline(_ name: String) throws -> MTLComputePipelineState {
      guard let f = lib.makeFunction(name: name) else { throw LabError.setup(name) }
      return try d.makeComputePipelineState(function: f)
    }
    let lut = tableCSV.split { $0 == "," || $0.isWhitespace }.map { Float($0)! / 4194304 }
    precondition(lut.count == 129*4)
    lookup = d.makeBuffer(bytes: lut,length: lut.count*4,options:.storageModeShared)!
    combine4 = try pipeline("blendFour")
    shared6 = try pipeline("sharedSix")
    shared7 = try pipeline("sharedSeven")
    shared4 = try pipeline("sharedFour")
    tiled = try pipeline("localPass")
    sharedFourCenter = try pipeline("sharedFourCenter")
    sharedSixCenter = try pipeline("sharedSixCenter")
    blendFourCenter = try pipeline("blendFourCenter")
    focusPreciseCenter = try pipeline("focusPreciseCenter")
    blendFourSampler = try pipeline("blendFourSampler")
    focusPreciseSampler = try pipeline("focusPreciseSampler")
    source = try pipeline("source")
    shrink = try pipeline("shrink")
    row = try pipeline("rowPass")
    col = try pipeline("colPass")
    focus = try pipeline("focus")
    precise = try pipeline("focusPrecise")
    probe = try pipeline("probe")
    var tables = [Version: MTLBuffer]()
    for v in Version.allCases {
      var t = v.params
      // Keep identical parameter storage sizes for both configurations.
      while t.count < 79 { t.append(0) }
      guard let buf = d.makeBuffer(bytes: t, length: t.count * 4, options: .storageModeShared)
      else { throw LabError.resource }
      tables[v] = buf
    }
    coefficients = tables
    let rp = MTLRenderPipelineDescriptor()
    rp.vertexFunction = lib.makeFunction(name: "vertexMain")
    rp.fragmentFunction = lib.makeFunction(name: "show")
    rp.colorAttachments[0].pixelFormat = .bgra8Unorm
    display = try d.makeRenderPipelineState(descriptor: rp)
  }
  func texture(_ w: Int, _ h: Int, _ f: MTLPixelFormat, _ count: Int = 1, shared: Bool = false)
    throws -> MTLTexture
  {
    let spec = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: f, width: w, height: h, mipmapped: false)
    spec.storageMode = shared ? .shared : .private
    spec.usage = [.shaderWrite, .shaderRead]
    if count > 1 {
      spec.textureType = .type2DArray
      spec.arrayLength = count
    }
    guard let tex = device.makeTexture(descriptor: spec) else { throw LabError.resource }
    return tex
  }
  func cmd() throws -> MTLCommandBuffer {
    guard let c = queue.makeCommandBuffer() else { throw LabError.resource }
    return c
  }
  @discardableResult func wait(_ c: MTLCommandBuffer) throws -> Double {
    c.commit()
    c.waitUntilCompleted()
    if let e = c.error { throw LabError.command(e.localizedDescription) }
    let elapsed = c.gpuEndTime - c.gpuStartTime
    guard c.status == .completed, c.gpuStartTime > 0, elapsed > 0 else {
      throw LabError.brokenClock
    }
    return elapsed * 1000
  }
  func displayFrame(
    _ c: MTLCommandBuffer, _ rp: MTLRenderPassDescriptor, _ a: MTLTexture, _ b: MTLTexture?,
    _ mode: Int
  ) throws {
    guard let r = c.makeRenderCommandEncoder(descriptor: rp) else { throw LabError.resource }
    r.setRenderPipelineState(display)
    r.setFragmentTexture(a, index: 0)
    r.setFragmentTexture(b ?? a, index: 1)
    var u = UInt32(mode)
    r.setFragmentBytes(&u, length: 4, index: 0)
    r.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    r.endEncoding()
  }
}

extension MTLCommandBuffer {
  func compute(
    _ pipe: MTLComputePipelineState, _ textures: [MTLTexture], _ w: Int, _ h: Int, _ n: Int = 1,
    _ configure: (MTLComputeCommandEncoder) -> Void
  ) throws {
    guard let e = makeComputeCommandEncoder() else { throw LabError.resource }
    e.setComputePipelineState(pipe)
    for (i, t) in textures.enumerated() { e.setTexture(t, index: i) }
    configure(e)
    e.dispatchThreads(
      MTLSize(width: w, height: h, depth: n),
      threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
    e.endEncoding()
  }
}

final class Stack {
  let horizontal, fields: MTLTexture
  var bytes: Int { horizontal.allocatedSize + fields.allocatedSize }
  init(_ e: Engine, _ w: Int, _ h: Int, _ f: MTLPixelFormat, _ n: Int) throws {
    horizontal = try e.texture(w, h, f, n)
    fields = try e.texture(w, h, f, n)
  }
  func build(_ e: Engine, _ c: MTLCommandBuffer, _ grid: MTLTexture, _ v: Version) throws {
    precondition(fields.arrayLength == v.count)
    let b = e.coefficients[v]
    precondition(v == .compact || v == .four)
    let pipe = e.storage == .full ? (v == .four ? e.shared4 : e.shared6)
      : (v == .four ? e.sharedFourCenter : e.sharedSixCenter)
    try c.compute(pipe, [grid, horizontal], grid.width, grid.height, 1) {
      $0.setBuffer(b, offset: 0, index: 0)
    }
    try c.compute(e.col, [horizontal, fields], grid.width, grid.height, v.count) {
      $0.setBuffer(b, offset: 0, index: 0)
    }
  }
}

final class Frame {
  let e: Engine, f: Setting
  let src, grid, out: MTLTexture
  var shared: Int { src.allocatedSize + grid.allocatedSize + out.allocatedSize }
  init(_ engine: Engine, _ setting: Setting) throws {
    e = engine
    f = setting
    src = try e.texture(f.width, f.height, .bgra8Unorm)
    grid = try e.texture(f.w, f.h, f.format)
    out = try e.texture(f.width, f.height, .bgra8Unorm)
  }
  func stack(_ v: Version) throws -> Stack { try Stack(e, f.w, f.h, e.storage == .full ? f.format : .rgba16Float, v.count) }
  func prepare(_ c: MTLCommandBuffer, _ pose: Pose) throws {
    var p = pose
    try c.compute(e.source, [e.city, e.alps, src], f.width, f.height) {
      $0.setBytes(&p, length: MemoryLayout<Pose>.stride, index: 0)
    }
    var s = f.scale
    try c.compute(e.shrink, [src, grid], f.w, f.h) { $0.setBytes(&s, length: 4, index: 0) }
  }
  func render(
    _ c: MTLCommandBuffer, _ pose: Pose, _ v: Version, _ stack: Stack, to target: MTLTexture? = nil
  ) throws {
    try stack.build(e, c, grid, v)
    var p = pose
    p.band.z = Float(f.scale)
    let blend: MTLComputePipelineState
    switch e.storage {
    case .full: blend = v == .four ? e.combine4 : e.precise
    case .half: blend = v == .four ? e.blendFourCenter : e.focusPreciseCenter
    case .hardware: blend = v == .four ? e.blendFourSampler : e.focusPreciseSampler
    }
    try c.compute(
      blend, [src, stack.fields, target ?? out], f.width, f.height
    ) {
      $0.setBuffer(v == .four ? e.lookup : e.coefficients[v], offset: 0, index: 0)
      $0.setBytes(&p, length: MemoryLayout<Pose>.stride, index: 1)
    }
  }
  func capture(_ pose: Pose, _ v: Version, _ s: Stack) throws -> [UInt8] {
    let c = try e.cmd()
    try prepare(c, pose)
    try render(c, pose, v, s)
    let len = f.width * f.height * 4
    guard let buf = e.device.makeBuffer(length: len, options: .storageModeShared),
      let blit = c.makeBlitCommandEncoder()
    else { throw LabError.resource }
    blit.copy(
      from: out, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
      sourceSize: MTLSize(width: f.width, height: f.height, depth: 1), to: buf,
      destinationOffset: 0, destinationBytesPerRow: f.width * 4, destinationBytesPerImage: len)
    blit.endEncoding()
    try e.wait(c)
    return Array(
      UnsafeBufferPointer(start: buf.contents().assumingMemoryBound(to: UInt8.self), count: len))
  }
}
