import Metal

// SDR only. A full overwrite of a distinct, readable, writable destination.
// Nothing outside the encoder sees the temporary fixed-point rectangles.
final class Borrow {
  let gpu: Engine
  let a: MTLTexture
  let w, h: Int
  init(_ gpu: Engine, _ w: Int, _ h: Int) {
    precondition(w >= 40 && h >= 40)
    self.gpu = gpu
    self.w = w
    self.h = h
    a = gpu.texture((w + 7) / 8 + 5, (h + 7) / 8 + 5, .rgba16Float)
    for name in ["splitTent", "splitArea", "splitReduce", "splitX", "splitY", "splitLift"]
    where gpu.pipelines[name] == nil {
      gpu.pipelines[name] = try! gpu.device.makeComputePipelineState(
        function: gpu.library.makeFunction(name: name)!)
    }
  }
  func operation(_ s: Double) -> Op {
    precondition((28...80).contains(s))
    let packet = Bridge(s, balanced: true).packet
    return { [gpu, w, h, a] cmd, src, dst in
      precondition(
        src !== dst && dst.width == w && dst.height == h && src.width == w && src.height == h)
      precondition(dst.pixelFormat == .bgra8Unorm && src.pixelFormat == .bgra8Unorm)
      let e = cmd.makeComputeCommandEncoder()!
      packet.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
      func pass(_ name: String, _ input: MTLTexture, _ output: MTLTexture, _ x: Int, _ y: Int) {
        e.setComputePipelineState(gpu.pipelines[name]!)
        e.setTexture(input, index: 0)
        e.setTexture(output, index: 1)
        e.dispatchThreads(
          MTLSize(width: x, height: y, depth: 1),
          threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
      }
      let x = (w + 15) / 16 + 5
      let y = (h + 15) / 16 + 5
      pass("splitTent", src, dst, (w + 3) / 4 + 8, (h + 3) / 4 + 8)
      gpu.run(e, "splitArea", dst, a)
      pass("splitReduce", a, dst, x, y)
      pass("splitX", dst, a, x, y)
      pass("splitY", a, dst, x, y)
      gpu.run(e, "splitLift", dst, a)
      gpu.run(e, "expandGrid", a, dst)
      e.endEncoding()
    }
  }
}
