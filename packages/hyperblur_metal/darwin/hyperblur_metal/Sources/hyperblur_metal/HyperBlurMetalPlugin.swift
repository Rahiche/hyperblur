import CoreImage
import CoreVideo
import Foundation
import MetalPerformanceShaders

#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

private enum Issue: Error {
  case unavailable, allocation, invalidInput, noFrame, command, unknownTexture
}

// Only copyPixelBuffer runs on Flutter's raster thread. The registry and
// channel replies live on the platform thread. All Metal work is serialized
// on a dedicated worker, including the wait before publishing a new surface.
private final class Surface: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var current: CVPixelBuffer?
  func publish(_ buffer: CVPixelBuffer) {
    lock.lock()
    current = buffer
    lock.unlock()
  }
  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    return current.map { Unmanaged.passRetained($0) }
  }

  // Explicit export only. The preview and benchmark never take this path.
  func rgba() throws -> Data {
    guard let buffer = copyPixelBuffer()?.takeRetainedValue() else { throw Issue.noFrame }
    guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else {
      throw Issue.allocation
    }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw Issue.allocation }
    let w = CVPixelBufferGetWidth(buffer)
    let h = CVPixelBufferGetHeight(buffer)
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    var out = Data(count: w * h * 4)
    out.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
      let target = bytes.bindMemory(to: UInt8.self)
      for y in 0..<h {
        let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
        for x in 0..<w {
          let i = (y * w + x) * 4
          let j = x * 4
          target[i] = row[j + 2]
          target[i + 1] = row[j + 1]
          target[i + 2] = row[j]
          target[i + 3] = row[j + 3]
        }
      }
    }
    return out
  }
}

private final class Engine {
  let device: MTLDevice
  let queue: MTLCommandQueue
  let filter: HyperBlur
  let cache: CVMetalTextureCache
  let pan, upload: MTLComputePipelineState
  lazy var ci = CIContext(
    mtlCommandQueue: queue,
    options: [
      .cacheIntermediates: false, .useSoftwareRenderer: false,
      .workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .workingFormat: CIFormat.RGBA8,
    ])

  init(_ source: String) throws {
    guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else {
      throw Issue.unavailable
    }
    device = d
    queue = q
    let library = try d.makeLibrary(source: source, options: nil)
    filter = try HyperBlur(device: d, library: library)
    guard let p = library.makeFunction(name: "hb_pan"),
      let u = library.makeFunction(name: "hb_upload")
    else { throw Issue.unavailable }
    pan = try d.makeComputePipelineState(function: p)
    upload = try d.makeComputePipelineState(function: u)
    var raw: CVMetalTextureCache?
    guard CVMetalTextureCacheCreate(nil, nil, d, nil, &raw) == kCVReturnSuccess, let raw else {
      throw Issue.allocation
    }
    cache = raw
  }

  func texture(_ w: Int, _ h: Int, staging: Bool = false) throws -> MTLTexture {
    let desc = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: staging ? .rgba8Unorm : .bgra8Unorm,
      width: w, height: h, mipmapped: false)
    desc.storageMode = staging ? .shared : .private
    desc.usage = staging ? [.shaderRead] : [.shaderRead, .shaderWrite]
    guard let t = device.makeTexture(descriptor: desc) else { throw Issue.allocation }
    return t
  }

  func dispatch(
    _ cmd: MTLCommandBuffer, _ kernel: MTLComputePipelineState, _ src: MTLTexture,
    _ dst: MTLTexture, _ offset: SIMD2<Float>? = nil
  ) throws {
    guard let e = cmd.makeComputeCommandEncoder() else { throw Issue.command }
    e.setComputePipelineState(kernel)
    e.setTexture(src, index: 0)
    e.setTexture(dst, index: 1)
    if var offset { e.setBytes(&offset, length: 8, index: 0) }
    e.dispatchThreads(
      MTLSize(width: dst.width, height: dst.height, depth: 1),
      threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
    e.endEncoding()
  }

  func finish(_ cmd: MTLCommandBuffer) throws {
    cmd.commit()
    cmd.waitUntilCompleted()
    if let error = cmd.error { throw error }
    guard cmd.status == .completed else { throw Issue.command }
  }
}

private final class Session {
  let surface = Surface()
  let engine: Engine
  let image: MTLTexture
  private let pool: CVPixelBufferPool
  private var shifted: MTLTexture?
  private var plan: HyperBlur.Plan?
  private var radius: Float?
  private var mps: MPSImageGaussianBlur?

  init(_ engine: Engine, _ args: [String: Any]) throws {
    guard let w = args["width"] as? Int, let h = args["height"] as? Int,
      (1...16384).contains(w), (1...16384).contains(h),
      let bytes = args["rgba"] as? FlutterStandardTypedData, bytes.data.count == w * h * 4
    else { throw Issue.invalidInput }
    self.engine = engine
    let attributes: [CFString: Any] = [
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
      kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:],
    ]
    var raw: CVPixelBufferPool?
    guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &raw) == kCVReturnSuccess,
      let raw
    else { throw Issue.allocation }
    pool = raw
    image = try engine.texture(w, h)
    let input = try engine.texture(w, h, staging: true)
    bytes.data.withUnsafeBytes { p in
      input.replace(
        region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
        withBytes: p.baseAddress!, bytesPerRow: w * 4)
    }
    guard let cmd = engine.queue.makeCommandBuffer() else { throw Issue.command }
    try engine.dispatch(cmd, engine.upload, input, image)
    try engine.finish(cmd)
  }

  func render(_ args: [String: Any]) throws -> Double {
    guard let method = args["method"] as? String,
      let strength = (args["strength"] as? NSNumber)?.floatValue, (12...80).contains(strength),
      let x = (args["x"] as? NSNumber)?.floatValue, let y = (args["y"] as? NSNumber)?.floatValue,
      x.isFinite, y.isFinite
    else { throw Issue.invalidInput }
    let w = image.width
    let h = image.height
    var buffer: CVPixelBuffer?
    var cv: CVMetalTexture?
    let usage: MTLTextureUsage = [.shaderRead, .shaderWrite, .renderTarget]
    let attrs = [kCVMetalTextureUsage: usage.rawValue] as CFDictionary
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer,
      CVMetalTextureCacheCreateTextureFromImage(
        nil, engine.cache, buffer, attrs, .bgra8Unorm, w, h, 0, &cv)
        == kCVReturnSuccess, let cv, let output = CVMetalTextureGetTexture(cv),
      let cmd = engine.queue.makeCommandBuffer()
    else { throw Issue.allocation }
    var input = image
    if x != 0 || y != 0 {
      if shifted == nil { shifted = try engine.texture(w, h) }
      input = shifted!
      try engine.dispatch(cmd, engine.pan, image, input, SIMD2(x, y))
    }
    switch method {
    case "hyperBlur":
      if plan == nil || strength != radius {
        plan = try engine.filter.plan(width: w, height: h, strength: strength)
        radius = strength
      }
      try plan!.encode(cmd, from: input, to: output)
    case "mps":
      if mps?.sigma != strength {
        mps = MPSImageGaussianBlur(device: engine.device, sigma: strength)
        mps?.edgeMode = .clamp
      }
      mps!.encode(commandBuffer: cmd, sourceTexture: input, destinationTexture: output)
    case "coreImage":
      guard let src = CIImage(mtlTexture: input, options: [.colorSpace: NSNull()]) else {
        throw Issue.invalidInput
      }
      let bounds = CGRect(x: 0, y: 0, width: w, height: h)
      let result = src.clampedToExtent().applyingFilter(
        "CIGaussianBlur",
        parameters: [kCIInputRadiusKey: strength]
      ).cropped(to: bounds)
      engine.ci.render(
        result, to: output, commandBuffer: cmd, bounds: bounds,
        colorSpace: CGColorSpaceCreateDeviceRGB())
    default: throw Issue.invalidInput
    }
    try withExtendedLifetime(cv) { try engine.finish(cmd) }
    surface.publish(buffer)
    return (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
  }
}

public final class HyperBlurMetalPlugin: NSObject, FlutterPlugin {
  private let worker = DispatchQueue(label: "org.hyperblur.metal", qos: .userInitiated)
  private let registry: FlutterTextureRegistry
  private var engine: Engine?
  private var sessions: [Int64: Session] = [:]

  private init(registry: FlutterTextureRegistry) { self.registry = registry }
  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let plugin = HyperBlurMetalPlugin(registry: registrar.textures())
      let messenger = registrar.messenger()
    #else
      let plugin = HyperBlurMetalPlugin(registry: registrar.textures)
      let messenger = registrar.messenger
    #endif
    let channel = FlutterMethodChannel(name: "org.hyperblur/metal", binaryMessenger: messenger)
    registrar.addMethodCallDelegate(plugin, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    worker.async { [self] in
      autoreleasepool {
        do {
          if call.method == "initialize" {
            if engine == nil {
              guard let source = args["source"] as? String else { throw Issue.invalidInput }
              engine = try Engine(source)
            }
            let device = engine!.device.name
            DispatchQueue.main.async { result(device) }
            return
          }
          if call.method == "create" {
            guard let engine else { throw Issue.unavailable }
            let session = try Session(engine, args)
            let time = try session.render(args)
            let id = DispatchQueue.main.sync { registry.register(session.surface) }
            sessions[id] = session
            DispatchQueue.main.async { [self] in
              registry.textureFrameAvailable(id)
              result(["id": id, "gpuMs": time])
            }
            return
          }
          guard let id = (args["id"] as? NSNumber)?.int64Value, let session = sessions[id]
          else { throw Issue.unknownTexture }
          switch call.method {
          case "render":
            let time = try session.render(args)
            DispatchQueue.main.async { [self] in
              registry.textureFrameAvailable(id)
              result(time)
            }
          case "rgba":
            let data = try session.surface.rgba()
            DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: data)) }
          case "dispose":
            sessions[id] = nil
            DispatchQueue.main.async { [self] in
              registry.unregisterTexture(id)
              result(nil)
            }
          default:
            DispatchQueue.main.async { result(FlutterMethodNotImplemented) }
          }
        } catch {
          DispatchQueue.main.async {
            result(
              FlutterError(
                code: "hyperblur_metal", message: String(describing: error), details: nil))
          }
        }
      }
    }
  }
}
