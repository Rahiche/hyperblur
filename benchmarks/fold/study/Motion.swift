import Foundation
import Metal

// CPU oracle for the Smol port. Direct overlaps, integer Gaussian taps,
// and analytic cubic basis values, without the GPU's paired lookups.
func smolLine(_ input: [Double], _ s: Double) -> [Double] {
  var a = input
  let n = input.count
  while s >= 6 * Double(n) / Double(a.count) {
    let m = (a.count + 1) / 2
    let r = Double(a.count) / Double(m)
    var next = [Double]()
    for j in 0..<m {
      let lo = Double(j) * r
      let hi = Double(j + 1) * r
      var sum = 0.0
      for i in Int(lo)..<min(a.count, Int(ceil(hi))) {
        sum += a[i] * (min(hi, Double(i + 1)) - max(lo, Double(i)))
      }
      next.append(sum / r)
    }
    a = next
  }
  let scale = Double(n) / Double(a.count)
  let v = (s * s + 1 / 12) / (scale * scale) - 5 / 12
  let radius = Int(ceil(4 * sqrt(v)))
  var weights = [Double]()
  for i in -radius...radius {
    let z = Double(abs(i)) / sqrt(v)
    let f = min(1, max(0, 4 - z))
    weights.append(exp(-z * z / 2) * f * f * (3 - 2 * f))
  }
  let norm = weights.reduce(0, +)
  let padded = [input.first!] + a + [input.last!]
  var blurred = [Double]()
  for i in padded.indices {
    var sum = 0.0
    for j in weights.indices {
      sum += weights[j] * padded[min(padded.count - 1, max(0, i + j - radius))]
    }
    blurred.append(sum / norm)
  }
  return (0..<n).map { i in
    let x = (Double(i) + 0.5) / scale + 0.5
    var sum = 0.0
    for j in (Int(x) - 1)...(Int(x) + 2) {
      let t = abs(x - Double(j))
      let k = t < 1 ? 4 - 6 * t * t + 3 * t * t * t : pow(2 - t, 3)
      sum += blurred[min(blurred.count - 1, max(0, j))] * k / 6
    }
    return sum
  }
}

// Exercise odd/even dimensions with a row-constant signal. Include borders.
// The CPU projects Dual's stencils and evaluates each full endpoint separately.
func checkPorts(_ gpu: Engine) {
  for w in [769, 1024, 1920, 2732] {
    let r = Rivals(gpu, w, 128)
    let src = gpu.texture(w, 128, .rgba16Float, shared: true)
    let dst = gpu.texture(w, 128, .rgba16Float, shared: true)
    var line = (0..<w).map { Double(($0 * 13) % 29) / 32 }
    line[0] = 1
    line[w - 1] = 0.125
    for x in w / 3..<w / 2 { line[x] = 1 }
    let row = line.map { SIMD4<Float16>(repeating: Float16($0)) }
    let data = Array(repeating: row, count: 128).flatMap { $0 }
    data.withUnsafeBytes {
      src.replace(
        region: MTLRegionMake2D(0, 0, w, 128), mipmapLevel: 0, withBytes: $0.baseAddress!,
        bytesPerRow: w * 8)
    }
    func endpoint(_ j: Int) -> [Double] {
      var a = line
      for i in 1...j { a = KawaseCurve.rescale(a, w >> i, true) }
      for i in (0..<j).reversed() { a = KawaseCurve.rescale(a, w >> i, false) }
      return a
    }
    for name in ["smol", "dual"] {
      var worst = 0.0
      var sum = 0.0
      for s in targets {
        let ref: [Double]
        if name == "smol" {
          ref = smolLine(line, s)
        } else {
          let (lo, t) = r.levels.match(s)
          let a = endpoint(lo)
          let b = endpoint(lo + 1)
          ref = a.indices.map { a[$0] + Double(t) * (b[$0] - a[$0]) }
        }
        let op = r.operation(name, s)
        _ = gpu.timed { op($0, src, dst) }
        var got = row
        got.withUnsafeMutableBytes {
          dst.getBytes(
            $0.baseAddress!, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 64, w, 1), mipmapLevel: 0)
        }
        for i in ref.indices {
          let e = 255 * abs(ref[i] - Double(got[i].x))
          sum += e
          worst = max(worst, e)
        }
      }
      print("oracle,\(w),\(name),\(number(sum/Double(w*targets.count))),\(number(worst))")
    }
  }
}

func motion(_ gpu: Engine) {
  checkPorts(gpu)
  let names = ["balanced", "fold", "smol", "dual"]
  for (w, h) in [(1920, 1080), (2732, 2048)] {
    let r = Rivals(gpu, w, h)
    let src = gpu.texture(w, h)
    let dst = gpu.texture(w, h)
    for i in -24..<240 {
      autoreleasepool {
        let s = 46 - 34 * cos(Double(i) * Double.pi / 60)
        _ = gpu.timed { gpu.draw($0, src, "scene", SIMD4(Float(i) / 60, 2, 0, 0)) }
        for j in 0..<4 {
          let name = names[(i + 24 + (i / 4 % 2 == 0 ? j : 4 - j)) % 4]
          let start = DispatchTime.now().uptimeNanoseconds
          let op = r.operation(name, s)
          let setup = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e3
          let ms = gpu.timed { op($0, src, dst) }
          let wall = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
          if i >= 0 {
            print(
              "moving,\(w),\(i),\(number(s)),\(name),\(number(ms)),\(number(setup)),\(number(wall))"
            )
          }
        }
      }
    }
    fflush(stdout)
  }
}
