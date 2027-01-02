import Foundation
import Metal

/// Same pan and wipe kernels as the app. One new pose per round, with both
/// the producer and the consumer re-encoded for every contestant.
final class Stream {
  private let pan, show: MTLComputePipelineState
  private let moving, filtered: MTLTexture

  init(_ gpu: GPU, _ s: Size) throws {
    let lib = try gpu.device.makeDefaultLibrary(bundle: .main)
    guard let a = lib.makeFunction(name: "panImage"), let b = lib.makeFunction(name: "showPair")
    else { throw Failure.command }
    pan = try gpu.device.makeComputePipelineState(function: a)
    show = try gpu.device.makeComputePipelineState(function: b)
    moving = try gpu.texture(s)
    filtered = try gpu.texture(s)
  }

  static func dispatch(
    _ cmd: MTLCommandBuffer, _ kernel: MTLComputePipelineState,
    _ textures: [MTLTexture], _ params: SIMD2<Float>
  ) throws {
    guard let e = cmd.makeComputeCommandEncoder(), let dst = textures.last else {
      throw Failure.command
    }
    e.setComputePipelineState(kernel)
    for (i, t) in textures.enumerated() { e.setTexture(t, index: i) }
    var args = params
    e.setBytes(&args, length: 8, index: 0)
    e.dispatchThreads(
      MTLSize(width: dst.width, height: dst.height, depth: 1),
      threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
    e.endEncoding()
  }

  func encode(
    _ cmd: MTLCommandBuffer, _ src: MTLTexture, _ dst: MTLTexture, _ index: Int,
    _ op: Operation
  ) throws {
    let time = Double(index) / 60
    let x = Float(sin(time * 0.7)) * Float(src.width) * 0.05
    let y = Float(cos(time * 0.41)) * Float(src.height) * 0.04
    try Self.dispatch(cmd, pan, [src, moving], SIMD2(x, y))
    try op(cmd, moving, filtered)
    try Self.dispatch(cmd, show, [moving, filtered, dst], SIMD2(0.42, 0))
  }
}
