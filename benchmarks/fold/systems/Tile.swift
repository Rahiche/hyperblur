import Metal

// Per stream. All encodes on the same serial command queue.
final class Tile {
  let gpu: Engine
  let a, b: MTLTexture
  let direct: Bool
  init(_ gpu: Engine, _ w: Int, _ h: Int, direct: Bool = false) {
    self.direct = direct
    let guardSize = direct ? 5 : 9
    self.gpu = gpu
    a = gpu.texture((w + 7) / 8 + guardSize, (h + 7) / 8 + guardSize, .rgba16Float)
    b = gpu.texture((w + 15) / 16 + 5, (h + 15) / 16 + 5, .rgba16Float)
    for key in [
      "directEight", "reduceEight", "tileDeposit", "tileQuick", "tileX", "tileY", "halveExact",
      "lift",
    ]
    where gpu.pipelines[key] == nil {
      gpu.pipelines[key] = try! gpu.device.makeComputePipelineState(
        function: gpu.library.makeFunction(name: key)!)
    }
  }
  func operation(_ s: Double, quick: Bool = false) -> Op {
    precondition((28...80).contains(s))
    let packet = Bridge(s, balanced: true, direct: direct).packet
    return { [gpu, a, b, direct] cmd, src, dst in
      let e = cmd.makeComputeCommandEncoder()!
      packet.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
      if direct {
        gpu.run(e, "directEight", src, a)
        gpu.run(e, "reduceEight", a, b)
      } else {
        e.setComputePipelineState(gpu.pipelines[quick ? "tileQuick" : "tileDeposit"]!)
        e.setTexture(src, index: 0)
        e.setTexture(a, index: 1)
        e.dispatchThreadgroups(
          MTLSize(width: (a.width + 15) / 16, height: (a.height + 15) / 16, depth: 1),
          threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        gpu.run(e, "halveExact", a, b)
      }
      e.setComputePipelineState(gpu.pipelines["tileX"]!)
      e.setTexture(b, index: 0)
      e.setTexture(a, index: 1)
      e.dispatchThreads(
        MTLSize(width: b.width, height: b.height, depth: 1),
        threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
      gpu.run(e, "tileY", a, b)
      gpu.run(e, "lift", b, a)
      gpu.run(e, "expandGrid", a, dst)
      e.endEncoding()
    }
  }
}
