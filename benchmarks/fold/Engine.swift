import Foundation
import MetalKit
import MetalPerformanceShaders

enum Method: String, CaseIterable {
  case fold, compact, mps
  #if PRIOR
    case prior
  #endif
}

final class Engine {
  let device = MTLCreateSystemDefaultDevice()!
  let queue: MTLCommandQueue
  let library: MTLLibrary
  var pipelines = [String: MTLComputePipelineState]()
  #if PRIOR
    let previous: HyperBlur
  #endif
  lazy var photos: [MTLTexture] = ["tokyo_neon", "alpine_golden"].map {
    try! MTKTextureLoader(device: device).newTexture(
      URL: Bundle.main.url(forResource: $0, withExtension: "jpg")!,
      options: [.SRGB: false, .textureUsage: MTLTextureUsage.shaderRead.rawValue])
  }

  init() {
    queue = device.makeCommandQueue()!
    library = try! device.makeLibrary(
      URL: Bundle.main.url(forResource: "default", withExtension: "metallib")!)
    #if PRIOR
      previous = try! HyperBlur(device: device)
    #endif
    for key in [
      "tent", "area", "restrict4", "horizontal", "vertical", "subdivide", "expandGrid", "scene",
      "probe", "present", "referenceAxis",
    ] {
      pipelines[key] = try! device.makeComputePipelineState(
        function: library.makeFunction(name: key)!)
    }
  }

  func texture(_ w: Int, _ h: Int, _ format: MTLPixelFormat = .bgra8Unorm, shared: Bool = false)
    -> MTLTexture
  {
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: format, width: w, height: h, mipmapped: false)
    d.storageMode = shared ? .shared : .private
    d.usage = [.shaderRead, .shaderWrite]
    return device.makeTexture(descriptor: d)!
  }

  func run(_ e: MTLComputeCommandEncoder, _ key: String, _ src: MTLTexture, _ dst: MTLTexture) {
    e.setComputePipelineState(pipelines[key]!)
    e.setTexture(src, index: 0)
    e.setTexture(dst, index: 1)
    e.dispatchThreads(
      MTLSize(width: dst.width, height: dst.height, depth: 1),
      threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
  }

  func draw(
    _ cmd: MTLCommandBuffer, _ dst: MTLTexture, _ key: String, _ p: SIMD4<Float>,
    first: MTLTexture? = nil, second: MTLTexture? = nil
  ) {
    let e = cmd.makeComputeCommandEncoder()!
    var p = p
    e.setBytes(&p, length: 16, index: 0)
    e.setTexture(second, index: 2)
    run(e, key, first ?? photos[0], dst)
    e.endEncoding()
  }

  func timed(_ body: (MTLCommandBuffer) -> Void) -> Double {
    let cmd = queue.makeCommandBuffer()!
    body(cmd)
    cmd.commit()
    cmd.waitUntilCompleted()
    precondition(cmd.status == .completed, "\(String(describing: cmd.error))")
    return (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
  }
}

// A serial queue can share one workspace across all animated strengths.
final class Workspace {
  let gpu: Engine
  let w, h: Int
  let first, area, small, intermediate, narrow, grid, refined, wide, wideX: MTLTexture
  init(_ gpu: Engine, _ w: Int, _ h: Int) {
    self.gpu = gpu
    self.w = w
    self.h = h
    func field(_ x: Int, _ y: Int) -> MTLTexture { gpu.texture(x, y, .rgba16Float) }
    let x = (w + 7) / 8
    let y = (h + 7) / 8
    first = field((w + 3) / 4 + 8, (h + 3) / 4 + 8)
    area = field(x + 17, y + 17)
    small = field((w + 31) / 32 + 13, (h + 31) / 32 + 13)
    intermediate = field(x + 3, area.height)
    narrow = field(x + 3, small.height)
    grid = field(x + 3, y + 3)
    wide = field((w + 15) / 16 + 3, (h + 15) / 16 + 3)
    wideX = field(wide.width, small.height)
    refined = field((w + 3) / 4 + 1, (h + 3) / 4 + 1)
  }

  lazy var packed = gpu.texture(first.width, first.height, .rgb10a2Unorm)
  var bytes: Int {
    [first, area, small, intermediate, narrow, grid, refined, wide, wideX].reduce(0) {
      $0 + $1.allocatedSize
    }
  }

  typealias Encode = (MTLCommandBuffer, MTLTexture, MTLTexture) -> Void
  func prepare(_ method: Method, _ sigma: Double) -> Encode {
    switch method {
    case .mps:
      let filter = MPSImageGaussianBlur(device: gpu.device, sigma: Float(sigma))
      filter.edgeMode = .clamp
      return { filter.encode(commandBuffer: $0, sourceTexture: $1, destinationTexture: $2) }
    #if PRIOR
      case .prior:
        let plan = try! gpu.previous.plan(width: w, height: h, strength: Float(sigma))
        return { try! plan.encode($0, from: $1, to: $2) }
    #endif
    case .fold, .compact:
      let first = method == .compact ? packed : self.first
      let plan = FoldPlan(sigma)
      var packet = [SIMD2<Float>](repeating: .zero, count: 2)
      packet[0] = SIMD2(
        Float(bitPattern: UInt32(plan.count)),
        Float(bitPattern: plan.wide ? 2 : plan.coarse ? 1 : 0))
      packet[1] = SIMD2(plan.refine, plan.refine > 0 ? 0.25 : plan.wide ? 0.0625 : 0.125)
      packet += plan.pairs
      return { [self] cmd, src, dst in
        let e = cmd.makeComputeCommandEncoder()!
        packet.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        gpu.run(e, "tent", src, first)
        gpu.run(e, "area", first, area)
        if plan.coarse { gpu.run(e, "restrict4", area, small) }
        let tmp = plan.wide ? wideX : plan.coarse ? narrow : intermediate
        let grid = plan.wide ? wide : self.grid
        gpu.run(e, "horizontal", plan.coarse ? small : area, tmp)
        gpu.run(e, "vertical", tmp, grid)
        if plan.refine > 0 { gpu.run(e, "subdivide", grid, refined) }
        let last = plan.refine > 0 ? refined : grid
        gpu.run(e, "expandGrid", last, dst)
        e.endEncoding()
      }
    }
  }
}
