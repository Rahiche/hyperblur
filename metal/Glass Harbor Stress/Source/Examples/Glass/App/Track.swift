import Foundation
import HyperBlurMetal
import Metal
import MetalPerformanceShaders

/// The interactive and timed paths use the same full-frame Metal passes.
struct Track {
  static let width = 1920, height = 1080

  private struct Viewport {
    var size: SIMD2<Float>
    var crop: SIMD2<Float>
    var turn: SIMD4<Float>
  }
  private let scene: MTLComputePipelineState
  private let pipeline: MTLRenderPipelineState

  init(device: MTLDevice, library: MTLLibrary) throws {
    let desc = MTLRenderPipelineDescriptor()
    desc.vertexFunction = library.makeFunction(name: "glassVertex")
    desc.fragmentFunction = library.makeFunction(name: "glassFragment")
    desc.colorAttachments[0].pixelFormat = .bgra8Unorm
    pipeline = try device.makeRenderPipelineState(descriptor: desc)
    guard let function = library.makeFunction(name: "lightRun") else {
      throw HyperBlurError.missingShader("lightRun")
    }
    scene = try device.makeComputePipelineState(function: function)
  }

  func generate(_ target: MTLTexture, on command: MTLCommandBuffer, at time: Double) throws {
    guard let e = command.makeComputeCommandEncoder() else { throw HyperBlurError.encoder }
    var seconds = Float(time)
    e.setComputePipelineState(scene)
    e.setTexture(target, index: 0)
    e.setBytes(&seconds, length: 4, index: 0)
    e.dispatchThreadgroups(
      MTLSize(width: (target.width + 15) / 16, height: (target.height + 7) / 8, depth: 1),
      threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
    e.endEncoding()
  }

  func compose(
    _ pass: MTLRenderPassDescriptor, on command: MTLCommandBuffer, source: MTLTexture,
    output: MTLTexture, hud: MTLTexture, drops: [SIMD4<Float>],
    turn: SIMD4<Float> = SIMD4(1, 0, 0, 1)
  ) throws {
    guard let target = pass.colorAttachments[0].texture else { throw HyperBlurError.encoder }
    let viewport = SIMD2(Float(target.width), Float(target.height))
    let w = Float(source.width)
    let h = Float(source.height)
    let ratio = abs(turn.x) < 0.5 ? h / w : w / h
    let display = viewport.x / viewport.y
    let crop = SIMD2(min(1, display / ratio), min(1, ratio / display))
    var params = Viewport(size: viewport, crop: crop, turn: turn)
    let bins = Field.tiles(drops, viewport)
    guard
      let tiles = command.device.makeBuffer(
        bytes: bins, length: bins.count, options: .storageModeShared),
      let encoder = command.makeRenderCommandEncoder(descriptor: pass)
    else { throw HyperBlurError.encoder }
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentBytes(&params, length: MemoryLayout<Viewport>.stride, index: 0)
    drops.withUnsafeBytes {
      encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1)
    }
    encoder.setFragmentBuffer(tiles, offset: 0, index: 2)
    encoder.setFragmentTexture(source, index: 0)
    encoder.setFragmentTexture(output, index: 1)
    encoder.setFragmentTexture(hud, index: 2)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
  }
}

/// Every layer is independently blurred from this frame's sharp source.
/// The shader interpolates neighboring radii across the screen, including
/// the entire background glow. No repeated passes on discarded outputs.
final class FocusStack {
  #if os(macOS)
    static let initial = 52
    static let limit = 64
  #else
    static let initial = 7
    static let limit = 24
  #endif
  struct Slice {
    let target: MTLTexture
    let hyper: HyperBlur.Plan
    let mps: MPSImageGaussianBlur
  }
  let levels: Int
  let layers: MTLTexture
  private var slices = [Slice]()

  static func descriptor() -> MTLTextureDescriptor {
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: Track.width, height: Track.height, mipmapped: false)
    d.storageMode = .private
    d.usage = [.shaderRead, .shaderWrite]
    return d
  }

  init(device: MTLDevice, filter: HyperBlur, levels: Int) throws {
    self.levels = levels
    let d = Self.descriptor()
    d.textureType = .type2DArray
    d.arrayLength = levels
    guard let layers = device.makeTexture(descriptor: d) else { throw HyperBlurError.allocation }
    self.layers = layers
    for i in 0..<levels {
      let sigma: Float = levels == 1 ? 32 : 16 + 64 * Float(i) / Float(levels - 1)
      guard
        let target = layers.makeTextureView(
          pixelFormat: .bgra8Unorm, textureType: .type2D, levels: 0..<1, slices: i..<(i + 1))
      else { throw HyperBlurError.allocation }
      let mps = MPSImageGaussianBlur(device: device, sigma: sigma)
      mps.edgeMode = .clamp
      let hyper = try filter.plan(width: Track.width, height: Track.height, strength: sigma)
      slices.append(Slice(target: target, hyper: hyper, mps: mps))
    }
  }

  func encode(_ command: MTLCommandBuffer, from source: MTLTexture, apple: Bool) throws {
    for slice in slices {
      if apple {
        slice.mps.encode(
          commandBuffer: command, sourceTexture: source, destinationTexture: slice.target)
      } else {
        try slice.hyper.encode(command, from: source, to: slice.target)
      }
    }
  }
}
