import Foundation
import Metal

// Real SDR moving premultiplied white square. A bright single pixel would
// fall below half a code at these spreads. Analytic Gaussian via CDF products.
func drift(_ gpu: Engine) {
  gpu.pipelines["movingSquare"] = try! gpu.device.makeComputePipelineState(
    function: gpu.library.makeFunction(name: "movingSquare")!)
  let n = 1024
  let r = Rivals(gpu, n, n)
  let src = gpu.texture(n, n)
  let dst = gpu.texture(n, n, shared: true)
  var bytes = [UInt8](repeating: 0, count: n * n * 4)
  func read() {
    bytes.withUnsafeMutableBytes {
      dst.getBytes(
        $0.baseAddress!, bytesPerRow: n * 4, from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
    }
  }
  for s in [28.0, 40, 56, 80] {
    let ref = Reference(s)
    let gold = (-448..<448).map { ref.value($0 + 31, true) - ref.value($0 - 32, true) }
    var ops = entries(r, r.tile, s, false)
    ops.append(Entry("borrow", r.borrow.operation(s), [r.borrow.a]))
    for item in ops {
      var loss = 0.0
      var bias = 0.0
      var offset = 0.0
      var alpha = 0
      var peak = 0.0
      for k in 0..<32 {
        let x = 495 + k
        let y = 500 + (k * 7) % 32
        _ = gpu.timed {
          gpu.draw($0, src, "movingSquare", SIMD4(Float(x), Float(y), 0, 0))
          item.op($0, src, dst)
        }
        read()
        var m = 0.0
        var dx = 0.0
        var dy = 0.0
        var l1 = 0.0
        for j in -448..<448 {
          let b = gold[j + 448]
          for i in -448..<448 {
            let index = ((j + y) * n + i + x) * 4
            let value = Double(bytes[index]) / 255
            alpha = max(alpha, abs(Int(bytes[index]) - Int(bytes[index + 3])))
            let error = abs(value - b * gold[i + 448])
            m += value
            dx += Double(i) * value
            dy += Double(j) * value
            l1 += error
            peak = max(peak, error * 255)
          }
        }
        offset = max(offset, hypot(dx, dy) / m)
        bias = max(bias, abs(1 - m / 3969))
        loss += l1 / 3969 / 64
      }
      print(
        "square,\(Int(s)),\(item.name),\(number(loss)),\(number(bias)),\(number(offset)),\(number(peak)),\(alpha)"
      )
      fflush(stdout)
    }
  }
  _ = gpu.timed { gpu.draw($0, src, "probe", SIMD4(512, 512, 0, 0)) }
  var prev = [Double](repeating: 0, count: n)
  let steps = (48...320).map { Double($0) / 4 } + [27.999, 28, 28.001]
  for (k, s) in steps.enumerated() {
    let op = s < 28 ? r.operation("balanced", s) : r.borrow.operation(s)
    let ref = Reference(s)
    _ = gpu.timed { op($0, src, dst) }
    bytes.withUnsafeMutableBytes {
      dst.getBytes(
        $0.baseAddress!, bytesPerRow: n * 4, from: MTLRegionMake2D(0, 512, n, 1), mipmapLevel: 0)
    }
    var delta = 0.0
    for i in 0..<n {
      let error = Double(bytes[4 * i + 2]) - 255 * ref.value(i - 512, true)
      delta = max(delta, abs(error - prev[i]))
      prev[i] = error
    }
    if k > 0 && k != steps.count - 3 { print("step,\(s),\(number(delta))") }
  }
  // Detect accidental sampling of stale pixels on odd sizes, even at borders.
  for (w, h) in [(41, 43), (769, 513), (1179, 2556)] {
    let a = gpu.texture(w, h)
    let b = gpu.texture(w, h, shared: true)
    let plan = Borrow(gpu, w, h)
    let op = plan.operation(80)
    func poisoned(_ v: Float) -> [UInt8] {
      _ = gpu.timed {
        gpu.draw($0, a, "scene", SIMD4(0.7, 0, 0, 0))
        for t in [b, plan.a] { gpu.draw($0, t, "movingSquare", SIMD4(v, v, 0, 0)) }
        op($0, a, b)
      }
      var buf = [UInt8](repeating: 0, count: w * h * 4)
      buf.withUnsafeMutableBytes {
        b.getBytes(
          $0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
      }
      return buf
    }
    precondition(poisoned(20) == poisoned(-100))
    print("poison,\(w),\(h),ok")
  }
  print("done")
}
