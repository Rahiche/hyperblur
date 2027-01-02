// Only included in the local benchmark executable. Opt in with --metal.
// Observe this process's submissions, with no waits on the render thread.
import Metal
import ObjectiveC.runtime
import QuartzCore

private final class MetalTiming {
  static let shared = MetalTiming()
  private let lock = NSLock()
  private let pending = DispatchGroup()
  var mirrorTime: Int64?
  private var records = [[Int64]]()

  func install(on controller: FlutterViewController) {
    guard ProcessInfo.processInfo.environment["HB_METAL"] == "1" else { return }
    let queue = MTLCreateSystemDefaultDevice()!.makeCommandQueue()!
    let sample = queue.makeCommandBuffer()!
    let cls: AnyClass = type(of: sample)
    let selector = #selector(MTLCommandBuffer.commit)
    let method = class_getInstanceMethod(cls, selector)!
    typealias Commit = @convention(c) (AnyObject, Selector) -> Void
    let submit = unsafeBitCast(method_getImplementation(method), to: Commit.self)
    let timed: @convention(block) (AnyObject) -> Void = { [self] object in
      let buffer = object as! MTLCommandBuffer
      // Flutter FrameTiming uses steady_clock (CLOCK_MONOTONIC_RAW on
      // macOS). Metal reports uptime, which excludes sleep.
      let timestamp = Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000)
      let offset = timestamp - Int64(CACurrentMediaTime() * 1e6)
      let show = Thread.isMainThread ? mirrorTime : nil
      pending.enter()
      buffer.addCompletedHandler { [self] finished in
        var row = [
          timestamp, offset + Int64(finished.gpuStartTime * 1e6),
          offset + Int64(finished.gpuEndTime * 1e6),
        ]
        if let show = show { row.append(show) }
        lock.lock()
        records.append(row)
        lock.unlock()
        pending.leave()
      }
      submit(object, selector)
    }
    // Override only on the concrete command buffer class in this process.
    class_replaceMethod(
      cls, selector, imp_implementationWithBlock(timed), method_getTypeEncoding(method))
    FlutterMethodChannel(name: "weave/timing", binaryMessenger: controller.engine.binaryMessenger)
      .setMethodCallHandler { [self] _, result in
        // Flutter can report rasterFinish before the last Metal completion.
        // Drain asynchronous callbacks only after the measured run.
        pending.notify(queue: .main) { [self] in
          lock.lock()
          let copy = records
          lock.unlock()
          result(copy)
        }
      }
  }
}
import Cocoa
import IOSurface
import Metal
import QuartzCore

private func cropGrid(_ w: Int, _ h: Int) -> CGRect {
  CGRect(x: 0.5 / CGFloat(w), y: 0.5 / CGFloat(h), width: 1.0 / 32, height: 1.0 / 32)
}

// Offline quality and motion only. Use a real Core Animation render
// of the packed IOSurface, including the crop and interpolation. Dart
// waits for the tagged picture first, so its knots are complete here.
private func compose(_ knots: MTLTexture, _ w: Int, _ h: Int) -> Data {
  precondition(knots.pixelFormat == .bgra8Unorm)
  let gpu = knots.device
  let surface = IOSurfaceCreate(
    [
      kIOSurfaceWidth: w, kIOSurfaceHeight: h, kIOSurfaceBytesPerElement: 4,
      kIOSurfacePixelFormat: 0x4247_5241,
    ] as CFDictionary)!
  let desc = MTLTextureDescriptor.texture2DDescriptor(
    pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
  desc.storageMode = .shared
  desc.usage = [.shaderRead, .renderTarget, .shaderWrite]
  let src = gpu.makeTexture(descriptor: desc, iosurface: surface, plane: 0)!
  let dst = gpu.makeTexture(descriptor: desc)!
  let queue = gpu.makeCommandQueue()!
  let cb = queue.makeCommandBuffer()!
  let e = cb.makeBlitCommandEncoder()!
  e.copy(
    from: knots, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(),
    sourceSize: MTLSize(width: knots.width, height: knots.height, depth: 1), to: src,
    destinationSlice: 0, destinationLevel: 0, destinationOrigin: .init())
  e.endEncoding()
  cb.commit()
  cb.waitUntilCompleted()
  let ca = CARenderer(mtlTexture: dst, options: [kCARendererMetalCommandQueue: queue])
  let layer = CALayer()
  CATransaction.begin()
  CATransaction.setDisableActions(true)
  layer.frame = CGRect(x: 0, y: 0, width: w, height: h)
  layer.contents = surface
  layer.contentsRect = cropGrid(w, h)
  layer.magnificationFilter = .linear
  let root = CALayer()
  root.isGeometryFlipped = true
  root.frame = layer.bounds
  root.addSublayer(layer)
  ca.layer = root
  ca.bounds = layer.bounds
  CATransaction.commit()
  CATransaction.flush()
  ca.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
  ca.addUpdate(ca.bounds)
  ca.render()
  ca.endFrame()
  let bytes = readLayer(dst, queue)
  ca.layer = nil
  return bytes
}

private func readLayer(_ dst: MTLTexture, _ queue: MTLCommandQueue) -> Data {
  let w = dst.width
  let h = dst.height
  let fence = queue.makeCommandBuffer()!
  fence.commit()
  fence.waitUntilCompleted()
  var bytes = Data(count: 4 * w * h)
  bytes.withUnsafeMutableBytes {
    // CARenderer's Metal destination starts at the bottom row.
    for y in 0..<h {
      dst.getBytes(
        $0.baseAddress!.advanced(by: 4 * w * (h - 1 - y)), bytesPerRow: 4 * w,
        from: MTLRegionMake2D(0, y, w, 1), mipmapLevel: 0)
    }
  }
  return bytes
}

// Optional live sensitivity test. Mirror every actual handoff into
// an independent full-size render target on the producer's serial queue.
// The operating system will still composite the original window separately.
private let capture = ProcessInfo.processInfo.environment["HB_CAPTURE"] == "1"
private let mirror = ProcessInfo.processInfo.environment["HB_MIRROR"] == "1"
private final class LayerMirror {
  private let renderer: CARenderer
  private let dst: MTLTexture
  func pixels() -> Data { readLayer(dst, queue) }
  private let content = CALayer()
  private let queue: MTLCommandQueue
  init(_ queue: MTLCommandQueue, _ w: Int, _ h: Int) {
    self.queue = queue
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    d.storageMode = capture ? .shared : .private
    d.usage = [.shaderRead, .shaderWrite, .renderTarget]
    dst = queue.device.makeTexture(descriptor: d)!
    renderer = CARenderer(mtlTexture: dst, options: [kCARendererMetalCommandQueue: queue])
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let root = CALayer()
    root.isGeometryFlipped = true
    root.frame = CGRect(x: 0, y: 0, width: w, height: h)
    content.frame = root.bounds
    content.magnificationFilter = .linear
    root.addSublayer(content)
    renderer.layer = root
    renderer.bounds = root.bounds
    CATransaction.commit()
  }
  func draw(_ surface: IOSurfaceRef, _ crop: CGRect, after buffer: MTLCommandBuffer, at show: Int64)
  {
    precondition(buffer.commandQueue === queue)
    precondition(
      buffer.status == .committed || buffer.status == .scheduled || buffer.status == .completed)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    content.contents = surface
    content.contentsRect = crop
    CATransaction.commit()
    CATransaction.flush()
    MetalTiming.shared.mirrorTime = show
    renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
    renderer.addUpdate(renderer.bounds)
    renderer.render()
    renderer.endFrame()
    MetalTiming.shared.mirrorTime = nil
  }
}
import FlutterMacOS
import Foundation
import IOSurface
import Metal
import ObjectiveC.runtime

// Local benchmark only. A direct frame replaces a marked onscreen MSAA
// resolve. The snapshot experiment packs the knots in the upper left of
// a tagged Picture.toImageSync result for expansion on the Flutter canvas.
// Both keep the producer's command buffer and read tile memory before
// endEncoding. This relies on the lab's exact passes and opaque geometry.
private let direct = ProcessInfo.processInfo.environment["HB_DIRECT"] == "1"
private let stripeCount = Int(ProcessInfo.processInfo.environment["HB_GROUPS"] ?? "4")!
private let intervals = UInt32(ProcessInfo.processInfo.environment["HB_INTERVALS"] ?? "255")!
private let useLayer =
  ProcessInfo.processInfo.environment["HB_METHODS"]?.split(separator: ",").contains(where: {
    $0 == "layer" || $0 == "tent" || $0 == "tent8"
  }) == true
private enum Route: Int {
  case chip = 17
  case write = 18
  case layer = 19
  case tent = 20
  case tent8 = 21
  var weighted: Bool { self == .tent || self == .tent8 }
  var scaled: Bool { weighted || self == .layer }
}
private final class WeavePass {
  let tile, tentTile, expand: MTLRenderPipelineState
  let pair, corners, write, joinTent, smoothTent: MTLComputePipelineState
  private var output: MTLTexture?
  let halves, cells, knots, partials, nodes: MTLTexture
  let width: Int, height: Int
  init(device: MTLDevice, library: MTLLibrary, target: MTLTexture) throws {
    width = target.width - (direct ? 0 : 1)
    height = target.height
    let nx = width / 32
    let ny = (height + 31) / 32
    let desc = MTLTileRenderPipelineDescriptor()
    desc.tileFunction = library.makeFunction(name: "reducePass")!
    desc.threadgroupSizeMatchesTileSize = false
    desc.rasterSampleCount = 4
    desc.colorAttachments[0].pixelFormat = target.pixelFormat
    tile = try device.makeRenderPipelineState(tileDescriptor: desc, options: [], reflection: nil)
    desc.tileFunction = library.makeFunction(name: "reduceTent")!
    tentTile = try device.makeRenderPipelineState(
      tileDescriptor: desc, options: [], reflection: nil)
    joinTent = try device.makeComputePipelineState(
      function: library.makeFunction(name: "joinTent")!)
    smoothTent = try device.makeComputePipelineState(
      function: library.makeFunction(name: "smoothTent")!)
    let draw = MTLRenderPipelineDescriptor()
    draw.vertexFunction = library.makeFunction(name: "cover")
    draw.fragmentFunction = library.makeFunction(name: "expandKnots")
    draw.colorAttachments[0].pixelFormat = target.pixelFormat
    expand = try device.makeRenderPipelineState(descriptor: draw)
    pair = try device.makeComputePipelineState(function: library.makeFunction(name: "pairRows")!)
    corners = try device.makeComputePipelineState(function: library.makeFunction(name: "corners")!)
    write = try device.makeComputePipelineState(function: library.makeFunction(name: "writeBlock")!)
    func scratch(_ w: Int, _ h: Int, _ format: MTLPixelFormat) -> MTLTexture {
      let d = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: format, width: w, height: h, mipmapped: false)
      d.storageMode = .private
      d.usage = [.shaderWrite, .shaderRead]
      return device.makeTexture(descriptor: d)!
    }
    halves = scratch(nx + 2, 2 * stripeCount * (ny + 2), .rgba16Float)
    partials = scratch(nx * 2 + 2, 2 * stripeCount * (ny + 2), .rgba16Float)
    nodes = scratch(nx + 3, ny + 3, .rgba16Float)
    cells = scratch(nx + 2, ny + 2, .rgba16Float)
    // Keep the active region away from partial copy blocks at the border.
    knots = scratch((nx + 8) / 8 * 8, (ny + 8) / 8 * 8, target.pixelFormat)
  }
  func reduce(_ e: MTLRenderCommandEncoder, _ route: Route) {
    precondition(e.tileWidth == 32 && e.tileHeight == 16)
    e.setRenderPipelineState(route.weighted ? tentTile : tile)
    e.setTileTexture(route.weighted ? partials : halves, index: 0)
    var size = SIMD2(UInt32(width), UInt32(height))
    e.setTileBytes(&size, length: 8, index: 0)
    e.dispatchThreadsPerTile(MTLSize(width: 16, height: 2 * stripeCount, depth: 1))
  }
  func finish(_ buffer: MTLCommandBuffer, _ target: MTLTexture, _ route: Route) {
    func run(_ p: MTLComputePipelineState, _ src: MTLTexture, _ dst: MTLTexture) {
      let e = buffer.makeComputeCommandEncoder()!
      e.setComputePipelineState(p)
      e.setTexture(src, index: 0)
      e.setTexture(dst, index: 1)
      if p === smoothTent {
        var snap: UInt32 = route == .tent8 ? intervals : 0
        e.setBytes(&snap, length: 4, index: 0)
      }
      let size = p === corners || p === smoothTent ? knots : dst
      e.dispatchThreads(
        MTLSize(width: size.width, height: size.height, depth: 1),
        threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
      e.endEncoding()
    }
    if route.weighted { run(joinTent, partials, nodes) } else { run(pair, halves, cells) }
    if route == .write {
      // Flutter picture textures can lack shaderWrite. Only those need
      // a same-format staging texture to read back the offline tests.
      var dst = target
      if !target.usage.contains(.shaderWrite) {
        precondition(target.iosurface == nil)
        if output == nil {
          let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: target.pixelFormat, width: width, height: height, mipmapped: false)
          d.storageMode = .private
          d.usage = .shaderWrite
          output = target.device.makeTexture(descriptor: d)!
        }
        dst = output!
      }
      let e = buffer.makeComputeCommandEncoder()!
      e.setComputePipelineState(write)
      e.setTexture(cells, index: 0)
      e.setTexture(dst, index: 1)
      e.dispatchThreadgroups(
        MTLSize(width: width / 32, height: (height + 31) / 32, depth: 1),
        threadsPerThreadgroup: MTLSize(width: 32, height: 8, depth: 1))
      e.endEncoding()
      if dst !== target {
        let blit = buffer.makeBlitCommandEncoder()!
        blit.copy(
          from: dst, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(),
          sourceSize: MTLSize(width: width, height: height, depth: 1), to: target,
          destinationSlice: 0, destinationLevel: 0, destinationOrigin: .init())
        blit.endEncoding()
      }
      return
    }
    let filter = route.weighted ? smoothTent : corners
    let grid = route.weighted ? nodes : cells
    if route.scaled && target.iosurface != nil {
      precondition(target.usage.contains(.shaderWrite))
      run(filter, grid, target)
      return
    }
    run(filter, grid, knots)
    if direct && !route.scaled {
      let draw = MTLRenderPassDescriptor()
      draw.colorAttachments[0].texture = target
      draw.colorAttachments[0].loadAction = .dontCare
      draw.colorAttachments[0].storeAction = .store
      let e = buffer.makeRenderCommandEncoder(descriptor: draw)!
      e.setRenderPipelineState(expand)
      e.setFragmentTexture(knots, index: 0)
      e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      e.endEncoding()
      return
    }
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
  private var stamps = [Int64](), kinds = [Int]()
  private var submissions = [UInt32: MTLCommandBuffer]()
  private var replay: LayerMirror?
  private var waiting: FlutterResult?
  private var screenCount = 0
  private var cropped = Set<UInt32>()
  private var observed = false
  private var scaled = 0, composed = 0
  private var readback: WeavePass?
  private var targets = [[Int64]](), shows = [[Int64]]()
  private var observer: NSKeyValueObservation?
  private weak var controller: FlutterViewController?
  private var trace = false
  // FlutterSurfaceManager assigns the first Flutter IOSurface to a CALayer
  // on the main thread. Observe that assignment without waiting for it.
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
        guard let self = self, let v = layer.contents,
          CFGetTypeID(v as CFTypeRef) == IOSurfaceGetTypeID()
        else { return }
        let surface = unsafeBitCast(v as AnyObject, to: IOSurfaceRef.self)
        let id = IOSurfaceGetID(surface)
        var scale = false
        if useLayer {
          self.lock.lock()
          scale = self.cropped.contains(id)
          self.lock.unlock()
          let crop =
            scale
            ? cropGrid(IOSurfaceGetWidth(surface), IOSurfaceGetHeight(surface))
            : CGRect(x: 0, y: 0, width: 1, height: 1)
          if layer.contentsRect != crop {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.magnificationFilter = .linear
            layer.contentsRect = crop
            CATransaction.commit()
          }
          if scale { self.scaled += 1 }
        }
        if self.trace || capture {
          let now = Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000)
          self.shows.append([now, Int64(id), scale ? 1 : 0])
          if mirror || capture {
            self.lock.lock()
            let buffer = self.submissions.removeValue(forKey: id)
            self.lock.unlock()
            if let buffer = buffer {
              if self.replay == nil {
                self.replay = LayerMirror(
                  buffer.commandQueue, IOSurfaceGetWidth(surface), IOSurfaceGetHeight(surface))
              }
              let crop = layer.contentsRect
              let receive = self.waiting
              self.waiting = nil
              // The KVO callback runs inside Flutter's layer transaction.
              // Render after it closes to avoid replaying the preceding pose.
              DispatchQueue.main.async {
                self.replay!.draw(surface, crop, after: buffer, at: now)
                if let receive = receive {
                  self.screenCount += 1
                  receive(FlutterStandardTypedData(bytes: self.replay!.pixels()))
                }
              }
            }
          }
        }
      }
      lock.lock()
      observed = true
      lock.unlock()
    }
  }
  private final class Pending {
    var route: Route? = direct ? nil : .chip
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
        if call.method == "observing" {
          observeLayer()
          reply(observed)
          return
        }
        if call.method == "capture" {
          precondition(capture && waiting == nil && observed)
          waiting = reply
          return
        }
        if call.method == "compose" {
          lock.lock()
          let p = readback!
          readback = nil
          composed += 1
          lock.unlock()
          reply(FlutterStandardTypedData(bytes: compose(p.knots, p.width, p.height)))
          return
        }
        if call.method == "stats" {
          lock.lock()
          let result: [String: Any] = [
            "direct": direct, "groups": stripeCount, "count": rendered, "mips": skipped,
            "intervals": Int(intervals), "captured": screenCount, "mirror": mirror,
            "composed": composed, "kinds": kinds,
            "scaled": scaled,
            "variants": Array(passes.keys),
            "stamps": stamps,
            "targets": targets, "shows": shows,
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
    if direct {
      // An opaque Flutter paint hides this small marker image. Only the
      // encoder that saw the marker is allowed to replace the MSAA resolve.
      let bind = #selector(MTLRenderCommandEncoder.setFragmentTexture(_:index:))
      let bindMethod = class_getInstanceMethod(encClass, bind)!
      typealias Bind = @convention(c) (AnyObject, Selector, MTLTexture?, Int) -> Void
      let original = unsafeBitCast(method_getImplementation(bindMethod), to: Bind.self)
      let replace: @convention(block) (AnyObject, MTLTexture?, Int) -> Void = { [self] obj, t, i in
        if let t = t, t.height == 13, let route = Route(rawValue: t.width) {
          (objc_getAssociatedObject(obj, &passKey) as? Pending)?.route = route
        }
        original(obj, bind, t, i)
      }
      class_replaceMethod(
        encClass, bind, imp_implementationWithBlock(replace), method_getTypeEncoding(bindMethod))
    }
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
      let e = obj as! MTLRenderCommandEncoder
      if useLayer, let surface = stage.target.iosurface {
        lock.lock()
        let id = IOSurfaceGetID(surface)
        if mirror || capture { submissions[id] = stage.buffer }
        if stage.route?.scaled == true && observed {
          cropped.insert(id)
        } else {
          cropped.remove(id)
          if stage.route?.scaled == true { stage.route = .chip }
        }
        lock.unlock()
      }
      if direct {
        e.setColorStoreAction(stage.route != nil ? .dontCare : .multisampleResolve, index: 0)
        if stage.route == nil {
          finish(obj, end)
          return
        }
      }
      stage.pass.reduce(e, stage.route!)
      finish(obj, end)
      stage.pass.finish(stage.buffer, stage.target, stage.route!)
      lock.lock()
      if stage.route?.scaled == true && stage.target.iosurface == nil {
        precondition(readback == nil)
        readback = stage.pass
      }
      rendered += 1
      if trace {
        kinds.append(stage.route!.rawValue)
        stamps.append(Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000))
      }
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
      // Record the backing surface before its render pass. The direct
      // path also has a single-sample expansion pass, hence resolve only.
      let a = rp.colorAttachments[0]!
      if trace || useLayer, let surface = a.resolveTexture?.iosurface {
        let time = Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000)
        lock.lock()
        targets.append([time, Int64(IOSurfaceGetID(surface))])
        if !observed && targets.count <= 16 {
          DispatchQueue.main.async { [self] in observeLayer() }
        }
        lock.unlock()
      }
      let marker = direct ? 0 : 1
      guard let t = a.resolveTexture,
        (direct && t.iosurface != nil) || t.mipmapLevelCount > 1,
        t.width == width + marker && t.height == width * 9 / 16
          || t.width == 1376 + marker && t.height == 768,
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
      if direct {
        desc.colorAttachments[0].storeAction = .unknown
      } else {
        desc.colorAttachments[0].resolveTexture = nil
        desc.colorAttachments[0].storeAction = .dontCare
      }
      desc.tileWidth = 32
      desc.tileHeight = 16
      let enc = orig(obj, selector, desc)!
      precondition(type(of: enc) === encClass)
      if !direct {
        objc_setAssociatedObject(
          t, &mipKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      }
      objc_setAssociatedObject(enc, &passKey, stage, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      return enc
    }
    class_replaceMethod(
      cls, selector, imp_implementationWithBlock(replacement), method_getTypeEncoding(method))
  }
}
