import Foundation
import Metal

public enum HyperBlurError: Error {
  case invalidSize, invalidStrength, allocation, incompatibleTexture, encoder
  case missingShader(String)
  case unsupportedDevice
}

/// Compile once per device. Pass the library containing HyperBlur.metal.
public final class HyperBlur {
  private let device: MTLDevice
  private let kernels: [String: MTLComputePipelineState]

  public init(device: MTLDevice, library: MTLLibrary) throws {
    guard device.supportsFamily(.apple4) else { throw HyperBlurError.unsupportedDevice }
    self.device = device
    var kernels: [String: MTLComputePipelineState] = [:]
    for name in ["tent4", "overlap", "x", "y", "refine", "expand", "area8", "short4", "tent8"] {
      guard let f = library.makeFunction(name: "hb_" + name) else {
        throw HyperBlurError.missingShader(name)
      }
      kernels[name] = try device.makeComputePipelineState(function: f)
    }
    self.kernels = kernels
  }

  /// Strength is in source pixels. Supported range 12...80.
  public func plan(width: Int, height: Int, strength: Float) throws -> Plan {
    try Plan(self, width, height, strength, variant: .standard)
  }

  // Internal controls for measuring the quality and cost of each stage.
  enum Variant { case standard, area, short, direct, precise, linear }

  /// A plan owns its scratch textures. Reuse on one serial command queue.
  public final class Plan {
    private let engine: HyperBlur
    private let width, height: Int
    private let reducer: String
    private let first, refined: MTLTexture?
    private let area, horizontal, grid: MTLTexture
    private let taps: [SIMD2<Float>]
    private let inverse: Float

    init(
      _ engine: HyperBlur, _ width: Int, _ height: Int, _ strength: Float,
      variant: Variant
    ) throws {
      guard width > 0, height > 0, width <= 16384, height <= 16384 else {
        throw HyperBlurError.invalidSize
      }
      guard (12...80).contains(strength) else { throw HyperBlurError.invalidStrength }
      self.engine = engine
      self.width = width
      self.height = height
      let refine = variant == .standard
      let stride = max(1, Int((strength / (refine ? 16 : 24)).rounded()))
      let step = stride * 8
      inverse = (refine ? 2 : 1) / Float(step)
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
      let columns = (width + step - 1) / step + (refine ? 3 : 1)
      let rows = (height + 7) / 8 + 4
      let integration: Float
      switch variant {
      case .area, .direct:
        first = nil
        reducer = variant == .area ? "area8" : "tent8"
        integration = variant == .area ? 5.25 : 10.75
      default:
        first = try texture((width + 3) / 4 + 8, (height + 3) / 4 + 8, byte: variant != .precise)
        reducer = variant == .short ? "short4" : "tent4"
        integration = variant == .short ? 13.916667 : 14.75
      }
      area = try texture((width + 7) / 8 + 4, rows)
      horizontal = try texture(columns, rows)
      grid = try texture(columns, (height + step - 1) / step + (refine ? 3 : 1))
      refined =
        refine
        ? try texture((width * 2 + step - 1) / step + 1, (height * 2 + step - 1) / step + 1) : nil

      // Remove approximate variances of integration and reconstruction.
      let reconstruction = Float(step * step) * (refine ? 7.0 / 24 : 1.0 / 6)
      let variance = (strength * strength - integration - reconstruction) / 64
      let count = Int(ceil(1.65 * sqrt(variance)))
      var weights = [SIMD2<Float>](repeating: .zero, count: 20)
      weights[0] = SIMD2(Float(stride), Float(count))
      weights[1].x = Float(2 - (refine ? stride : 0))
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

    /// Encode only. Caller commits. Distinct, single-sample BGRA8 textures.
    public func encode(_ command: MTLCommandBuffer, from input: MTLTexture, to output: MTLTexture)
      throws
    {
      guard input !== output, input.width == width, input.height == height,
        output.width == width, output.height == height,
        input.textureType == .type2D, output.textureType == .type2D,
        input.pixelFormat == .bgra8Unorm, output.pixelFormat == .bgra8Unorm,
        input.usage.isEmpty || input.usage.contains(.shaderRead),
        output.usage.isEmpty || output.usage.contains(.shaderWrite)
      else { throw HyperBlurError.incompatibleTexture }
      guard let e = command.makeComputeCommandEncoder() else { throw HyperBlurError.encoder }
      func pass(_ key: String, _ src: MTLTexture, _ dst: MTLTexture) {
        e.setComputePipelineState(engine.kernels[key]!)
        e.setTexture(src, index: 0)
        e.setTexture(dst, index: 1)
        e.dispatchThreads(
          MTLSize(width: dst.width, height: dst.height, depth: 1),
          threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
      }
      if let first {
        pass(reducer, input, first)
        pass("overlap", first, area)
      } else {
        pass(reducer, input, area)
      }
      taps.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
      pass("x", area, horizontal)
      pass("y", horizontal, grid)
      if let refined { pass("refine", grid, refined) }
      var scale = inverse
      e.setBytes(&scale, length: 4, index: 0)
      pass("expand", refined ?? grid, output)
      e.endEncoding()
    }
  }
}
