import Foundation
import Metal

// Same first two measured frames as the timing run, with final BGRA8 rounding.
func detail(
  _ gpu: Engine, _ ops: [Entry], _ key: String, _ s: Double, _ src: MTLTexture, _ dst: MTLTexture,
  _ start: Int, _ input: (Int) -> Void
) {
  let h = src.height
  let temp = gpu.texture(128, h, .rgba32Float)
  let out = gpu.texture(128, h, .rgba32Float, shared: true)
  let params = SIMD4(Float(s), 0.375, 0, 0)
  func read() -> [Float] {
    var a = [Float](repeating: 0, count: 4 * 128 * h)
    a.withUnsafeMutableBytes {
      out.getBytes(
        $0.baseAddress!, bytesPerRow: 128 * 16, from: MTLRegionMake2D(0, 0, 128, h), mipmapLevel: 0)
    }
    return a
  }
  var previous = [[Float]](repeating: [], count: ops.count)
  for t in 0...1 {
    input(start + t)
    _ = gpu.timed {
      gpu.draw($0, temp, "checkColumns", params, first: src)
      gpu.draw($0, out, "referenceAxis", SIMD4(Float(s), 1, 0, 0), first: temp)
    }
    let truth = read()
    var original = [Float]()
    for (k, item) in ops.enumerated() {
      _ = gpu.timed {
        item.op($0, src, dst)
        gpu.draw($0, out, "gatherImage", params, first: dst)
      }
      let result = read()
      if k == 0 { original = result }
      var error = [Float](repeating: 0, count: truth.count)
      var total = 0.0
      var peak = 0.0
      var delta = 0.0
      var bias = 0.0
      var diff = 0.0
      for i in truth.indices where i % 4 != 3 {
        let v = (result[i] - truth[i]) * 255
        let e = abs(Double(v))
        error[i] = v
        total += e
        peak = max(peak, e)
        bias += Double(v)
        diff = max(diff, Double(abs(result[i] - original[i])) * 255)
        if t > 0 { delta += Double(abs(v - previous[k][i])) }
      }
      previous[k] = error
      let n = Double(128 * h * 3)
      print(
        "image,\(key),\(item.name),\(t),\(number(total/n)),\(number(peak)),\(number(bias/n)),\(number(delta/n)),\(number(diff))"
      )
    }
  }
  fflush(stdout)
}

// Native 8-bit edge test includes the BGRA-only shipping prototype.
// Compare phase-averaged 10–90 widths, and aligned error across single-pixel steps.
func measureEdges(_ gpu: Engine, _ extended: Bool, _ borrow: Bool) {
  let r = Rivals(gpu, 1024, 128)
  let tile = Tile(gpu, 1024, 128)
  let src = gpu.texture(1024, 128)
  let dst = gpu.texture(1024, 128, shared: true)
  var pixels = [UInt8](repeating: 0, count: 4096)
  for s in [28.0, 40, 56, 80] {
    let ref = Reference(s)
    var items = entries(r, tile, s, true)
    if borrow { items.append(Entry("borrow", r.borrow.operation(s), [r.borrow.a])) }
    if extended { items.append(Entry("direct", r.direct.operation(s), [r.direct.a, r.direct.b])) }
    for item in items {
      var cdf = [Double](repeating: 0, count: 768)
      var last = cdf
      var err = 0.0
      var jump = 0.0
      for t in 0..<128 {
        let edge = 448 + t
        _ = gpu.timed {
          gpu.draw($0, src, "probe", SIMD4(Float(edge), 64, 0, 0))
          item.op($0, src, dst)
        }
        pixels.withUnsafeMutableBytes {
          dst.getBytes(
            $0.baseAddress!, bytesPerRow: 4096, from: MTLRegionMake2D(0, 64, 1024, 1),
            mipmapLevel: 0)
        }
        for j in cdf.indices {
          let u = Double(pixels[(edge + j - 384) * 4 + 2])
          cdf[j] += u / 128
          err += abs(u - 255 * ref.value(j - 384, true))
          if t > 0 { jump = max(jump, abs(u - last[j])) }
          last[j] = u
        }
      }
      func cross(_ value: Double) -> Double {
        let j = cdf.firstIndex(where: { $0 >= value })!
        return Double(j - 1) + (value - cdf[j - 1]) / (cdf[j] - cdf[j - 1])
      }
      print(
        "width,\(Int(s)),\(item.name),\(number((cross(229.5)-cross(25.5))/2.563103)),\(number(err/128/768)),\(jump)"
      )
      fflush(stdout)
    }
  }
  if extended { sweepTest(r, "direct") } else { sweepTest(r, "tile") }
  lightTest(
    gpu, methods: extended ? ["direct", "tile"] : ["tile", "quick9"], strengths: [28, 40, 56, 80])
}
