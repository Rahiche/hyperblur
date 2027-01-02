import Foundation
import Metal

extension HyperBlur {
  public enum FocusMask {
    /// The normalized focus line is y = center + slope * (x - 0.5).
    case band(center: Float, slope: Float)
    /// Red channel in [0,1], sampled at normalized output coordinates.
    case texture(MTLTexture)
  }
  /// Strengths are approximate Gaussian sigmas in input pixels. Provide one
  /// to nine increasing values in 12...80. Black preserves the input, and
  /// white selects the largest strength.
  public func variablePlan(width: Int, height: Int, strengths: [Float] = [12, 26.832815, 60]) throws
    -> VariablePlan
  {
    try VariablePlan(self, width, height, strengths)
  }

  /// Reuse on a serial command queue. Render into a distinct BGRA8 target.
  public final class VariablePlan {
    private let device: MTLDevice
    private let width, height: Int
    private let levels: [Float]
    private let pipeline: MTLRenderPipelineState
    private let fuse, quarter, down, axis: MTLComputePipelineState
    private let bases: [Int: MTLTexture], scratch: [Int: MTLTexture], fields: [MTLTexture]
    private let steps: [Int]
    private let passes: [[SIMD4<Float>]]
    private let offsets: [SIMD2<Float>]
    @_spi(Benchmark) public enum Strategy: String { case fused, split, box, dense }
    fileprivate init(_ hb: HyperBlur, _ w: Int, _ h: Int, _ sigmas: [Float]) throws {
      guard (1...16384).contains(w), (1...16384).contains(h) else {
        throw HyperBlurError.invalidSize
      }
      guard (1...9).contains(sigmas.count), sigmas.allSatisfy({ (12...80).contains($0) }),
        zip(sigmas, sigmas.dropFirst()).allSatisfy({ $0 < $1 })
      else { throw HyperBlurError.invalidStrength }
      width = w
      height = h
      device = hb.device
      let radii: [Float] = [0, 2.3, 5] + sigmas
      levels = radii
      func function(_ key: String) throws -> MTLFunction {
        guard let f = hb.library.makeFunction(name: "hb_" + key) else {
          throw HyperBlurError.missingShader(key)
        }
        return f
      }
      func compute(_ key: String) throws -> MTLComputePipelineState {
        try hb.device.makeComputePipelineState(function: function(key))
      }
      fuse = try compute("fuse")
      quarter = try compute("quarter")
      down = try compute("down")
      axis = try compute("axis")
      let pipelineDesc = MTLRenderPipelineDescriptor()
      pipelineDesc.vertexFunction = try function("vertex")
      pipelineDesc.fragmentFunction = try function("variable")
      pipelineDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
      pipeline = try hb.device.makeRenderPipelineState(descriptor: pipelineDesc)
      func make(_ step: Int) throws -> MTLTexture {
        let border = step == 4 ? 8 : 4
        let d = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: step == 4 ? .rgba8Unorm : .rgba16Float,
          width: (w + step - 1) / step + border, height: (h + step - 1) / step + border,
          mipmapped: false)
        d.storageMode = .private
        d.usage = [.shaderRead, .shaderWrite]
        guard let t = hb.device.makeTexture(descriptor: d) else { throw HyperBlurError.allocation }
        return t
      }
      let strides = sigmas.map { $0 >= 48 ? 32 : ($0 >= 24 ? 16 : 8) }
      steps = strides
      var base = [Int: MTLTexture]()
      var temp = [Int: MTLTexture]()
      for step in [4, 8, 16, 32] where step <= strides.last! {
        base[step] = try make(step)
        if strides.contains(step) { temp[step] = try make(step) }
      }
      bases = base
      scratch = temp
      fields = try strides.map(make)
      offsets =
        [SIMD2<Float>(1, 0), SIMD2(0.25, 4), SIMD2(0.125, 2)]
        + strides.map { SIMD2(1 / Float($0), 2) }
      // Convert sigma to unsigned distance from the focus line. No level
      // outside its two neighboring strengths can contribute to the blend.
      func distance(_ sigma: Float) -> Float {
        let y = sigma / sigmas.last!
        return 0.062 + 0.378 * (0.5 - sin(asin(1 - 2 * y) / 3))
      }
      var filters = [[SIMD4<Float>]]()
      for (i, sigma) in sigmas.enumerated() {
        let step = Float(strides[i])
        // Quarter filter variance 2.25, then binomial reductions add
        // .75 times the previous stride squared. Linear expansion adds s²/6.
        let variance = (sigma * sigma - (step * step / 4 - 1.75) - step * step / 6) / (step * step)
        let count = min(8, Int(ceil(1.75 * sqrt(variance))))
        var params = [SIMD4<Float>](repeating: .zero, count: 7)
        params[0] = SIMD4(
          step, distance(radii[i + 2]),
          i + 1 == sigmas.count ? Float.greatestFiniteMagnitude : distance(radii[i + 4]),
          Float(count))
        params[2] = SIMD4(1 / Float(w), 1 / Float(h), 0, 0)
        var total: Float = 0
        for j in 0..<count {
          let x = Float(2 * j)
          let a: Float = j == 0 ? 0.5 : exp(-x * x / (2 * variance))
          let b = exp(-(x + 1) * (x + 1) / (2 * variance))
          let pos = (j % 2) * 2
          params[3 + j / 2][pos] = x + b / (a + b)
          params[3 + j / 2][pos + 1] = a + b
          total += 2 * (a + b)
        }
        for j in 0..<count { params[3 + j / 2][2 * (j % 2) + 1] /= total }
        filters.append(params)
      }
      passes = filters
    }

    /// Sum of Metal allocation sizes for this plan's private textures.
    public var scratchBytes: Int {
      (Array(bases.values) + Array(scratch.values) + fields).reduce(0) { $0 + $1.allocatedSize }
    }

    private func validate(_ command: MTLCommandBuffer, _ source: MTLTexture, _ mask: FocusMask)
      throws
    {
      guard command.device === device, source.device === device, source.textureType == .type2D,
        source.width == width, source.height == height, source.pixelFormat == .bgra8Unorm,
        !source.isFramebufferOnly, source.usage.isEmpty || source.usage.contains(.shaderRead)
      else { throw HyperBlurError.incompatibleTexture }
      guard command.status == .notEnqueued || command.status == .enqueued else {
        throw HyperBlurError.encoder
      }
      switch mask {
      case .band(let c, let s):
        guard c.isFinite, s.isFinite else { throw HyperBlurError.invalidStrength }
      case .texture(let m):
        guard m.device === device, m.textureType == .type2D, !m.isFramebufferOnly,
          [.r8Unorm, .r16Float, .r32Float, .bgra8Unorm, .rgba8Unorm].contains(m.pixelFormat),
          m.usage.isEmpty || m.usage.contains(.shaderRead)
        else { throw HyperBlurError.incompatibleTexture }
      }
    }

    /// Creates a single-attachment render pass. The output must be a
    /// distinct, renderable BGRA8Unorm texture, possibly at preview size.
    public func encode(
      _ command: MTLCommandBuffer, from source: MTLTexture, mask: FocusMask,
      to output: MTLTexture
    ) throws {
      let pass = MTLRenderPassDescriptor()
      pass.colorAttachments[0].texture = output
      pass.colorAttachments[0].loadAction = .dontCare
      pass.colorAttachments[0].storeAction = .store
      try encode(command, from: source, mask: mask, into: pass)
    }

    /// Render directly into an existing single-sample BGRA8 pass. Ends the
    /// encoder it creates. The output may differ in size from the input.
    public func encode(
      _ command: MTLCommandBuffer, from source: MTLTexture, mask: FocusMask,
      into pass: MTLRenderPassDescriptor
    ) throws {
      guard let dst = pass.colorAttachments[0].texture, dst !== source, dst.device === device,
        dst.pixelFormat == .bgra8Unorm, dst.sampleCount == 1, dst.textureType == .type2D,
        dst.usage.isEmpty || dst.usage.contains(.renderTarget),
        (1..<8).allSatisfy({ pass.colorAttachments[$0].texture == nil }),
        pass.depthAttachment.texture == nil, pass.stencilAttachment.texture == nil
      else { throw HyperBlurError.incompatibleTexture }
      if case .texture(let m) = mask {
        guard m !== dst, m.pixelFormat != .r32Float || device.supports32BitFloatFiltering
        else { throw HyperBlurError.incompatibleTexture }
      }
      try process(command, from: source, mask: mask, into: pass, strategy: .fused)
    }
    @_spi(Benchmark) public func process(
      _ command: MTLCommandBuffer, from source: MTLTexture, mask: FocusMask,
      into pass: MTLRenderPassDescriptor, strategy: Strategy
    ) throws {
      try validate(command, source, mask)
      guard let e = command.makeComputeCommandEncoder() else { throw HyperBlurError.encoder }
      let q = bases[4]!
      let a = bases[8]!
      func run(_ state: MTLComputePipelineState, _ src: MTLTexture, _ dst: MTLTexture, _ y: Int = 8)
      {
        e.setComputePipelineState(state)
        e.setTexture(src, index: 0)
        e.setTexture(dst, index: 1)
        e.dispatchThreadgroups(
          MTLSize(width: (dst.width + 15) / 16, height: (dst.height + y - 1) / y, depth: 1),
          threadsPerThreadgroup: MTLSize(width: 16, height: y, depth: 1))
      }
      if strategy == .split {
        run(quarter, source, q)
        var origin: Float = 1
        e.setBytes(&origin, length: 4, index: 0)
        run(down, q, a)
      } else {
        var box: UInt32 = strategy == .box ? 1 : 0
        e.setBytes(&box, length: 4, index: 0)
        e.setTexture(a, index: 2)
        run(fuse, source, q, 16)
        e.setTexture(nil, index: 2)
      }
      for step in [16, 32] {
        if let target = bases[step] {
          var origin: Float = -1
          e.setBytes(&origin, length: 4, index: 0)
          run(down, bases[step / 2]!, target)
        }
      }
      for i in steps.indices {
        let step = steps[i]
        let tmp = scratch[step]!
        var p = passes[i]
        for horizontal in [true, false] {
          if case .band(let c, let slope) = mask, strategy != .dense {
            let halo = horizontal ? (2 * p[0].w + 2) : 2
            p[1] = SIMD4(c, slope, 0, halo * Float(step))
          } else {
            p[1].w = -1
          }
          p[2].z = horizontal ? 1 : 0
          p[2].w = horizontal ? 0 : 1
          p.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
          run(axis, horizontal ? bases[step]! : tmp, horizontal ? tmp : fields[i])
        }
      }
      e.endEncoding()
      try composite(
        command, images: [source, q, a] + fields, layout: offsets, mask: mask, into: pass)
    }

    /// Used by the test targets so both competitors get identical final rendering.
    @_spi(Benchmark) public func composite(
      _ cmd: MTLCommandBuffer, images: [MTLTexture], layout: [SIMD2<Float>],
      mask: FocusMask, into pass: MTLRenderPassDescriptor
    ) throws {
      guard let dst = pass.colorAttachments[0].texture, dst.pixelFormat == .bgra8Unorm,
        dst.sampleCount == 1, dst.device === device,
        dst.usage.isEmpty || dst.usage.contains(.renderTarget),
        images.count == levels.count, layout.count == levels.count,
        !images.contains(where: { $0 === dst })
      else { throw HyperBlurError.incompatibleTexture }
      var guide = images[0]
      var params = [SIMD4<Float>](repeating: .zero, count: 14)
      switch mask {
      case .band(let c, let slope): params[0] = SIMD4(c, slope, levels.last!, 0)
      case .texture(let m):
        guard m !== dst else { throw HyperBlurError.incompatibleTexture }
        guide = m
        params[0] = SIMD4(0, 0, levels.last!, 1)
      }
      params[1] = SIMD4(Float(width), Float(height), Float(levels.count), 0)
      for i in levels.indices {
        let v = levels[i] * levels[i]
        params[i + 2] = SIMD4(v, layout[i].x, layout[i].y, i == 0 ? 0 : 1 / (v - params[i + 1].x))
      }
      guard let r = cmd.makeRenderCommandEncoder(descriptor: pass) else {
        throw HyperBlurError.encoder
      }
      r.setRenderPipelineState(pipeline)
      for i in 0..<12 { r.setFragmentTexture(i < images.count ? images[i] : images[0], index: i) }
      r.setFragmentTexture(guide, index: 12)
      params.withUnsafeBytes { r.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0) }
      r.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      r.endEncoding()
    }
  }
}
