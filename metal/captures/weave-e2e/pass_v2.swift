import FlutterMacOS
import Foundation
import IOSurface
import Metal
import ObjectiveC.runtime

// Only the benchmark app opts in. The first pass is Impeller's ordinary
// opaque Picture.toImageSync draw. Keep its original command buffer, use
// tile memory before endEncoding and return a small image in the upper
// left corner of the snapshot. The Flutter compositor expands this image.
private let stripeCount = Int(ProcessInfo.processInfo.environment["HB_GROUPS"] ?? "4")!
private final class WeavePass {
  let tile: MTLRenderPipelineState
  let pair, corners: MTLComputePipelineState
  let halves, cells, knots: MTLTexture
  let width: Int, height: Int
  init(device: MTLDevice, library: MTLLibrary, target: MTLTexture) throws {
    width = target.width - 1
    height = target.height
    let nx = width / 32
    let ny = (height + 31) / 32
    let desc = MTLTileRenderPipelineDescriptor()
    desc.tileFunction = library.makeFunction(name: "reducePass")!
    desc.threadgroupSizeMatchesTileSize = false
    desc.rasterSampleCount = 4
    desc.colorAttachments[0].pixelFormat = target.pixelFormat
    tile = try device.makeRenderPipelineState(tileDescriptor: desc, options: [], reflection: nil)
    pair = try device.makeComputePipelineState(function: library.makeFunction(name: "pairRows")!)
    corners = try device.makeComputePipelineState(function: library.makeFunction(name: "corners")!)
    func scratch(_ w: Int, _ h: Int, _ format: MTLPixelFormat) -> MTLTexture {
      let d = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: format, width: w, height: h, mipmapped: false)
      d.storageMode = .private
      d.usage = [.shaderWrite, .shaderRead]
      return device.makeTexture(descriptor: d)!
    }
    halves = scratch(nx + 2, 2 * stripeCount * (ny + 2), .rgba16Float)
    cells = scratch(nx + 2, ny + 2, .rgba16Float)
    // Keep the active region away from partial copy blocks at the border.
    knots = scratch((nx + 8) / 8 * 8, (ny + 8) / 8 * 8, target.pixelFormat)
  }
  func reduce(_ e: MTLRenderCommandEncoder) {
    precondition(e.tileWidth == 32 && e.tileHeight == 16)
    e.setRenderPipelineState(tile)
    e.setTileTexture(halves, index: 0)
    var size = SIMD2(UInt32(width), UInt32(height))
    e.setTileBytes(&size, length: 8, index: 0)
    e.dispatchThreadsPerTile(MTLSize(width: 8, height: 4 * stripeCount, depth: 1))
  }
  func finish(_ buffer: MTLCommandBuffer, _ target: MTLTexture) {
    func run(_ p: MTLComputePipelineState, _ src: MTLTexture, _ dst: MTLTexture) {
      let e = buffer.makeComputeCommandEncoder()!
      e.setComputePipelineState(p)
      e.setTexture(src, index: 0)
      e.setTexture(dst, index: 1)
      e.dispatchThreads(
        MTLSize(width: dst.width, height: dst.height, depth: 1),
        threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
      e.endEncoding()
    }
    run(pair, halves, cells)
    run(corners, cells, knots)
    let blit = buffer.makeBlitCommandEncoder()!
    blit.copy(
      from: knots, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(),
      sourceSize: MTLSize(width: knots.width, height: knots.height, depth: 1),
      to: target, destinationSlice: 0, destinationLevel: 0, destinationOrigin: .init())
    blit.endEncoding()
  }
}

private final class PassStudy {
  static let shared = PassStudy()
  private var passKey: UInt8 = 0
  private var mipKey: UInt8 = 0
  private let lock = NSLock()
  private var rendered = 0, skipped = 0
  private var passes = [String: WeavePass]()
  private var stamps = [Int64]()
  private var targets = [[Int64]](), shows = [[Int64]]()
  private var observer: NSKeyValueObservation?
  private weak var controller: FlutterViewController?
  private var trace = false
  private func observeLayer() {
    guard observer == nil, let root = controller?.view.layer else { return }
    func find(_ layer: CALayer) -> CALayer? {
      if let v = layer.contents, CFGetTypeID(v as CFTypeRef) == IOSurfaceGetTypeID() {
        return layer
      }
      for sub in layer.sublayers ?? [] {
        if let result = find(sub) { return result }
      }
      return nil
    }
    if let layer = find(root) {
      observer = layer.observe(\.contents, options: [.new]) { [weak self] layer, _ in
        let now = Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000)
        guard let self = self, let v = layer.contents,
          CFGetTypeID(v as CFTypeRef) == IOSurfaceGetTypeID()
        else { return }
        let surface = unsafeBitCast(v as AnyObject, to: IOSurfaceRef.self)
        self.shows.append([now, Int64(IOSurfaceGetID(surface))])
      }
    }
  }
  private final class Pending {
    let pass: WeavePass, buffer: MTLCommandBuffer, target: MTLTexture
    init(_ p: WeavePass, _ b: MTLCommandBuffer, _ t: MTLTexture) {
      pass = p
      buffer = b
      target = t
    }
  }
  func install(_ controller: FlutterViewController) {
    self.controller = controller
    FlutterMethodChannel(name: "weave/pass", binaryMessenger: controller.engine.binaryMessenger)
      .setMethodCallHandler { [self] call, reply in
        if call.method == "stats" {
          lock.lock()
          let result: [String: Any] = [
            "groups": stripeCount, "count": rendered, "mips": skipped,
            "variants": Array(passes.keys), "stamps": stamps, "targets": targets, "shows": shows,
          ]
          lock.unlock()
          reply(result)
          return
        }
        guard call.method == "setup", let p = call.arguments as? [String: Any],
          let shader = p["shader"] as? String, let width = p["width"] as? Int,
          let gpu = MTLCreateSystemDefaultDevice(), gpu.supportsFamily(.apple7)
        else {
          reply(FlutterError(code: "chip", message: "Unsupported GPU", details: nil))
          return
        }
        do {
          trace = ProcessInfo.processInfo.environment["HB_METAL"] == "1"
          let options = MTLCompileOptions()
          options.preprocessorMacros = ["WEAVE_GROUPS": NSNumber(value: stripeCount)]
          let lib = try gpu.makeLibrary(source: shader, options: options)
          guard lib.functionNames.contains("reducePass"), [1, 2, 4, 8].contains(stripeCount),
            try gpu.makeComputePipelineState(function: lib.makeFunction(name: "pairRows")!)
              .threadExecutionWidth == 32
          else {
            reply(
              FlutterError(code: "chip", message: "Unexpected SIMD width or layout", details: nil))
            return
          }
          try enable(gpu, lib, width)
          reply(gpu.name)
        } catch {
          reply(FlutterError(code: "chip", message: String(describing: error), details: nil))
        }
      }
  }
  private func enable(_ gpu: MTLDevice, _ lib: MTLLibrary, _ width: Int) throws {
    let cb = gpu.makeCommandQueue()!.makeCommandBuffer()!
    let sample = MTLRenderPassDescriptor()
    let dummy = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: 32, height: 32, mipmapped: false)
    dummy.usage = .renderTarget
    sample.colorAttachments[0].texture = gpu.makeTexture(descriptor: dummy)!
    let encoder = cb.makeRenderCommandEncoder(descriptor: sample)!
    let encClass: AnyClass = type(of: encoder)
    encoder.endEncoding()
    let blit = cb.makeBlitCommandEncoder()!
    let blitClass: AnyClass = type(of: blit)
    blit.endEncoding()
    let end = #selector(MTLCommandEncoder.endEncoding)
    let endMethod = class_getInstanceMethod(encClass, end)!
    typealias End = @convention(c) (AnyObject, Selector) -> Void
    let finish = unsafeBitCast(method_getImplementation(endMethod), to: End.self)
    let wrapEnd: @convention(block) (AnyObject) -> Void = { [self] obj in
      guard let stage = objc_getAssociatedObject(obj, &passKey) as? Pending else {
        finish(obj, end)
        return
      }
      objc_setAssociatedObject(obj, &passKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      stage.pass.reduce(obj as! MTLRenderCommandEncoder)
      finish(obj, end)
      stage.pass.finish(stage.buffer, stage.target)
      lock.lock()
      rendered += 1
      stamps.append(Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000))
      lock.unlock()
    }
    class_replaceMethod(
      encClass, end, imp_implementationWithBlock(wrapEnd), method_getTypeEncoding(endMethod))
    let mip = #selector(MTLBlitCommandEncoder.generateMipmaps(for:))
    let mipMethod = class_getInstanceMethod(blitClass, mip)!
    typealias Mip = @convention(c) (AnyObject, Selector, MTLTexture) -> Void
    let generate = unsafeBitCast(method_getImplementation(mipMethod), to: Mip.self)
    let wrapMip: @convention(block) (AnyObject, MTLTexture) -> Void = { [self] obj, texture in
      if objc_getAssociatedObject(texture, &mipKey) != nil {
        objc_setAssociatedObject(texture, &mipKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        lock.lock()
        skipped += 1
        lock.unlock()
      } else {
        generate(obj, mip, texture)
      }
    }
    class_replaceMethod(
      blitClass, mip, imp_implementationWithBlock(wrapMip), method_getTypeEncoding(mipMethod))
    let cls: AnyClass = type(of: cb)
    let selector = #selector(MTLCommandBuffer.makeRenderCommandEncoder(descriptor:))
    let method = class_getInstanceMethod(cls, selector)!
    typealias Make = @convention(c) (AnyObject, Selector, MTLRenderPassDescriptor) -> AnyObject?
    let orig = unsafeBitCast(method_getImplementation(method), to: Make.self)
    let replacement: @convention(block) (AnyObject, MTLRenderPassDescriptor) -> AnyObject? = {
      [self] obj, rp in
      // Only the lab requests a one-column marker on a mipmapped snapshot.
      let a = rp.colorAttachments[0]!
      if trace, let surface = (a.resolveTexture ?? a.texture)?.iosurface {
        let time = Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000)
        lock.lock()
        targets.append([time, Int64(IOSurfaceGetID(surface))])
        if targets.count <= 16 {
          DispatchQueue.main.async { [self] in observeLayer() }
        }
        lock.unlock()
      }
      guard let t = a.resolveTexture, t.mipmapLevelCount > 1,
        t.width == width + 1 && t.height == width * 9 / 16 || t.width == 1377 && t.height == 768,
        a.texture?.sampleCount == 4, a.storeAction == .multisampleResolve
      else {
        return orig(obj, selector, rp)
      }
      let cb = obj as! MTLCommandBuffer
      let key = "\(t.width)x\(t.height)-\(t.pixelFormat.rawValue)"
      lock.lock()
      if passes[key] == nil {
        do { passes[key] = try WeavePass(device: gpu, library: lib, target: t) } catch {
          fatalError("WEAVE_FAILED \(error)")
        }
      }
      let stage = Pending(passes[key]!, cb, t)
      lock.unlock()
      let desc = rp.copy() as! MTLRenderPassDescriptor
      desc.colorAttachments[0].resolveTexture = nil
      desc.colorAttachments[0].storeAction = .dontCare
      desc.tileWidth = 32
      desc.tileHeight = 16
      let enc = orig(obj, selector, desc)!
      precondition(type(of: enc) === encClass)
      objc_setAssociatedObject(
        t, &mipKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      objc_setAssociatedObject(enc, &passKey, stage, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      return enc
    }
    class_replaceMethod(
      cls, selector, imp_implementationWithBlock(replacement), method_getTypeEncoding(method))
  }
}
