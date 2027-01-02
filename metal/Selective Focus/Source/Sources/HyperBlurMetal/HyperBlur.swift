import Foundation
import Metal

public enum HyperBlurError: Error {
  case invalidSize, invalidStrength, allocation, incompatibleTexture, encoder
  case missingLibrary
  case missingShader(String)
  case unsupportedDevice
}

/// Wide, approximate blur for premultiplied BGRA8 textures with clamped borders.
/// Create once per device and reuse across plans.
public final class HyperBlur {
  private let device: MTLDevice
  private let kernels: [String: MTLComputePipelineState]

  /// Loads the package's Metal functions. Do this during setup, off the render path.
  public init(device: MTLDevice) throws {
    #if !targetEnvironment(simulator)
      guard device.supportsFamily(.apple4) else { throw HyperBlurError.unsupportedDevice }
    #endif
    self.device = device
    let library: MTLLibrary
    let bundle = Bundle.module
    if bundle.url(forResource: "default", withExtension: "metallib") != nil {
      // Xcode processes the package shader into a private default library.
      library = try device.makeDefaultLibrary(bundle: bundle)
    } else if let file = bundle.url(forResource: "HyperBlur", withExtension: "metal") {
      // Command-line SwiftPM copies the Metal source instead.
      library = try device.makeLibrary(
        source: String(contentsOf: file, encoding: .utf8), options: nil)
    } else {
      throw HyperBlurError.missingLibrary
    }
    var kernels: [String: MTLComputePipelineState] = [:]
    for name in ["tent4", "overlap", "x", "y", "refine", "expand"] {
      guard let f = library.makeFunction(name: "hb_" + name) else {
        throw HyperBlurError.missingShader(name)
      }
      kernels[name] = try device.makeComputePipelineState(function: f)
    }
    self.kernels = kernels
  }

  /// Strength is in source pixels. Supported range 12...80.
  public func plan(width: Int, height: Int, strength: Float) throws -> Plan {
    try Plan(self, width, height, strength)
  }

  /// A plan owns its scratch textures. Reuse on one serial command queue.
  public final class Plan {
    private let engine: HyperBlur
    private let width, height: Int
    private let first, refined: MTLTexture
    private let area, horizontal, grid: MTLTexture
    private let taps: [SIMD2<Float>]
    private let inverse: Float

    fileprivate init(_ engine: HyperBlur, _ width: Int, _ height: Int, _ strength: Float) throws {
      guard width > 0, height > 0, width <= 16384, height <= 16384 else {
        throw HyperBlurError.invalidSize
      }
      guard (12...80).contains(strength) else { throw HyperBlurError.invalidStrength }
      self.engine = engine
      self.width = width
      self.height = height
      let stride = max(1, Int((strength / 16).rounded()))
      let step = stride * 8
      inverse = 2 / Float(step)
      func texture(_ w: Int, _ h: Int, byte: Bool = false) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: byte ? .rgba8Unorm : .rgba16Float,
          width: w, height: h, mipmapped: false)
        d.storageMode = .private
        d.usage = [.shaderRead, .shaderWrite]
        guard let t = engine.device.makeTexture(descriptor: d) else {
          throw HyperBlurError.allocation
        }
        return t
      }
      // Two rings of 8px cells include the transition AND a fully clamped
      // sample. This matters when just the outermost source column is lit.
      let columns = (width + step - 1) / step + 3
      let rows = (height + 7) / 8 + 4
      first = try texture((width + 3) / 4 + 8, (height + 3) / 4 + 8, byte: true)
      area = try texture((width + 7) / 8 + 4, rows)
      horizontal = try texture(columns, rows)
      grid = try texture(columns, (height + step - 1) / step + 3)
      refined = try texture((width * 2 + step - 1) / step + 1, (height * 2 + step - 1) / step + 1)

      // Remove approximate variances of integration and reconstruction.
      let reconstruction = Float(step * step) * (7.0 / 24)
      let variance = (strength * strength - 14.75 - reconstruction) / 64
      let count = Int(ceil(1.65 * sqrt(variance)))
      var weights = [SIMD2<Float>](repeating: .zero, count: 20)
      weights[0] = SIMD2(Float(stride), Float(count))
      weights[1].x = Float(2 - stride)
      var total: Float = 0
      for i in 0..<count {
        let x = Float(2 * i) + 0.5
        let a = exp(-x * x / (2 * variance))
        let b = exp(-(x + 1) * (x + 1) / (2 * variance))
        weights[i + 2] = SIMD2(x + b / (a + b), a + b)
        total += 2 * (a + b)
      }
      for i in 2...count + 1 { weights[i].y /= total }
      taps = weights
    }

    /// Appends six compute passes. No upload, commit, readback or wait.
    /// Supply an uncommitted buffer with no encoder active and non-overlapping,
    /// single-sample 2D BGRA8Unorm textures on the same device.
    /// Use a separate plan for each independently executing queue.
    public func encode(_ command: MTLCommandBuffer, from input: MTLTexture, to output: MTLTexture)
      throws
    {
      guard command.device === engine.device, input.device === engine.device,
        output.device === engine.device, !input.isFramebufferOnly, !output.isFramebufferOnly,
        input.sampleCount == 1, output.sampleCount == 1,
        input !== output, input.width == width, input.height == height,
        output.width == width, output.height == height,
        input.textureType == .type2D, output.textureType == .type2D,
        input.pixelFormat == .bgra8Unorm, output.pixelFormat == .bgra8Unorm,
        input.usage.isEmpty || input.usage.contains(.shaderRead),
        output.usage.isEmpty || output.usage.contains(.shaderWrite)
      else { throw HyperBlurError.incompatibleTexture }
      guard command.status == .notEnqueued || command.status == .enqueued else {
        throw HyperBlurError.encoder
      }
      guard let e = command.makeComputeCommandEncoder() else { throw HyperBlurError.encoder }
      func pass(_ key: String, _ src: MTLTexture, _ dst: MTLTexture) {
        e.setComputePipelineState(engine.kernels[key]!)
        e.setTexture(src, index: 0)
        e.setTexture(dst, index: 1)
        #if targetEnvironment(simulator)
          // Simulator may lack nonuniform dispatch. Use powers of two dividing
          // each dimension exactly so shaders never run outside the texture.
          let x = min(16, dst.width & -dst.width)
          let y = min(8, dst.height & -dst.height)
          e.dispatchThreadgroups(
            MTLSize(width: dst.width / x, height: dst.height / y, depth: 1),
            threadsPerThreadgroup: MTLSize(width: x, height: y, depth: 1))
        #else
          e.dispatchThreads(
            MTLSize(width: dst.width, height: dst.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
        #endif
      }
      pass("tent4", input, first)
      pass("overlap", first, area)
      taps.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
      pass("x", area, horizontal)
      pass("y", horizontal, grid)
      pass("refine", grid, refined)
      var scale = inverse
      e.setBytes(&scale, length: 4, index: 0)
      pass("expand", refined, output)
      e.endEncoding()
    }
  }
}

// Experimental hooks for the variable-radius benchmark only. The original
// public Plan.encode above is left unchanged for both full-size comparisons.
extension HyperBlur.Plan {
  public var reducedSource: MTLTexture { area }
  public var quarterSource: MTLTexture { first }
  public var field: MTLTexture { refined }
  public var fieldScale: Float { inverse }

  private func stage(_ e: MTLComputeCommandEncoder, _ name: String, _ a: MTLTexture, _ b: MTLTexture) {
    e.setComputePipelineState(engine.kernels[name]!)
    e.setTexture(a, index: 0)
    e.setTexture(b, index: 1)
    #if targetEnvironment(simulator)
    let x = min(16, b.width & -b.width), y = min(8, b.height & -b.height)
    e.dispatchThreadgroups(MTLSize(width: b.width/x, height: b.height/y, depth: 1),
      threadsPerThreadgroup: MTLSize(width: x, height: y, depth: 1))
    #else
    e.dispatchThreads(MTLSize(width: b.width, height: b.height, depth: 1),
      threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
    #endif
  }

  public func prepare(_ e: MTLComputeCommandEncoder, from input: MTLTexture) {
    stage(e, "tent4", input, first)
    stage(e, "overlap", first, area)
  }

  public func buildField(_ e: MTLComputeCommandEncoder, from shared: MTLTexture) {
    taps.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
    stage(e, "x", shared, horizontal)
    stage(e, "y", horizontal, grid)
    stage(e, "refine", grid, refined)
  }
}
