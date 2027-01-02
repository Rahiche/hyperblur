import Foundation
import Metal

// A discrete, normalized reference independent of the Metal filter and MPS.
struct Reference {
  let taps, cdf: [Double]
  let radius: Int
  init(_ sigma: Double) {
    let r = Int(ceil(6 * sigma))
    radius = r
    let a = (-r...r).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
    let sum = a.reduce(0, +)
    taps = a.map { $0 / sum }
    var acc = 0.0
    cdf = taps.map {
      acc += $0
      return acc
    }
  }
  func value(_ i: Int, _ edge: Bool = false) -> Double {
    if i < -radius { return 0 }
    if i > radius { return edge ? 1 : 0 }
    return edge ? cdf[i + radius] : taps[i + radius]
  }
}

func quality(_ gpu: Engine) {
  let w = 1024
  let h = 64
  let ws = Workspace(gpu, w, h)
  let input = gpu.texture(w, h)
  let output = gpu.texture(w, h, shared: true)
  var row = [UInt8](repeating: 0, count: 4 * w)
  func sample(_ x: Float, _ operation: Workspace.Encode) {
    _ = gpu.timed {
      gpu.draw($0, input, "probe", SIMD4(x, 32, 0, 0))
      operation($0, input, output)
    }
    row.withUnsafeMutableBytes {
      output.getBytes(
        $0.baseAddress!, bytesPerRow: $0.count, from: MTLRegionMake2D(0, 32, w, 1), mipmapLevel: 0)
    }
  }
  for method in Method.allCases {
    for sigma in [12.0, 24, 36, 40, 52, 64, 80] {
      let operation = ws.prepare(method, sigma)
      let ref = Reference(sigma)
      var prev = [Double](repeating: 0, count: w)
      var comb = [UInt8](repeating: 0, count: w)
      var peak = 0.0
      var jump = 0.0
      var combJump = 0
      var dc = 0
      for k in 0...128 {
        let step = 496 + k / 4
        let f = Double(k % 4) / 4
        sample(Float(step) + Float(f), operation)
        for i in 0..<w {
          let target = ref.value(i - step, true) * (1 - f) + ref.value(i - step - 1, true) * f
          let err = Double(row[4 * i + 2]) - 255 * target
          peak = max(peak, abs(err))
          if k > 0 {
            jump = max(jump, abs(err - prev[i]))
            if (416..<608).contains(i) {
              combJump = max(combJump, abs(Int(row[4 * i]) - Int(comb[i])))
            }
          }
          dc = max(dc, 255 - Int(row[4 * i + 3]))
          comb[i] = row[4 * i]
          prev[i] = err
        }
      }
      print(
        "motion,\(method.rawValue),\(Int(sigma)),\(number(peak)),\(number(jump)),\(combJump),\(dc)")
    }
    // Quarter-unit sweeps and vanishingly small steps straddling switches.
    var sweeps: [[Double]] = [(48...320).map { Double($0) / 4 }]
    for t in [18.0, 24, 32, 40, 52, 56, 72] { sweeps.append([t - 0.001, t, t + 0.001]) }
    for sweep in sweeps {
      var previous = [Double](repeating: 0, count: w)
      var jump = 0.0
      var whereAt = 0.0
      for (k, sigma) in sweep.enumerated() {
        sample(515.25, ws.prepare(method, sigma))
        let ref = Reference(sigma)
        for i in 0..<w {
          let err =
            Double(row[4 * i + 2]) - 255
            * (0.75 * ref.value(i - 515, true) + 0.25 * ref.value(i - 516, true))
          let change = abs(err - previous[i])
          if k > 0 && change > jump {
            jump = change
            whereAt = sigma
          }
          previous[i] = err
        }
      }
      print(
        "sweep,\(method.rawValue),\(sweep.count>3 ? "all":String(Int(sweep[1]))),\(number(jump)),\(whereAt)"
      )
    }
    fflush(stdout)
  }
  points(gpu)
  photos(gpu)
}

// Retain sub-code highlights in a half output, even though the demo displays
// BGRA8. Test both directions, avoiding the border for the finite kernel.
func points(_ gpu: Engine) {
  let n = 896
  let ws = Workspace(gpu, n, n)
  let input = gpu.texture(n, n)
  let result = gpu.texture(n, n, .rgba16Float, shared: true)
  var data = [Float16](repeating: 0, count: 4 * n * n)
  for method in [Method.fold, .compact] {
    for sigma in [12.0, 24, 36, 40, 52, 64, 80] {
      let op = ws.prepare(method, sigma)
      let ref = Reference(sigma)
      var massError = 0.0
      var drift = 0.0
      var tv = 0.0
      var widthError = 0.0
      for k in 0..<32 {
        let x = 432 + k
        let y = 432 + (k * 7 + k / 4) % 32
        _ = gpu.timed {
          gpu.draw($0, input, "probe", SIMD4(Float(x), Float(y), 1, 0))
          op($0, input, result)
        }
        data.withUnsafeMutableBytes {
          result.getBytes(
            $0.baseAddress!, bytesPerRow: 8 * n, from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
        }
        var sum = 0.0
        var mx = 0.0
        var my = 0.0
        var m2 = 0.0
        var diff = 0.0
        for j in 0..<n {
          let gy = ref.value(j - y)
          for i in 0..<n {
            let v = Double(data[4 * (j * n + i) + 2])
            let a = Double(i - x)
            let b = Double(j - y)
            sum += v
            mx += v * a
            my += v * b
            m2 += v * (a * a + b * b)
            diff += abs(v - gy * ref.value(i - x))
          }
        }
        massError = max(massError, abs(sum - 1))
        drift = max(drift, hypot(mx, my) / sum)
        tv = max(tv, diff / 2)
        widthError = max(widthError, abs(sqrt(m2 / (2 * sum)) / sigma - 1))
      }
      print(
        "point,\(method.rawValue),\(Int(sigma)),\(number(massError)),\(number(drift)),\(number(tv)),\(number(widthError))"
      )
      fflush(stdout)
    }
  }
}

func photos(_ gpu: Engine) {
  let w = 769
  let h = 513
  let n = w * h
  let workspace = Workspace(gpu, w, h)
  let src = gpu.texture(w, h)
  let dst = gpu.texture(w, h, shared: true)
  let tmp = gpu.texture(w, h, .rgba32Float)
  let ref = gpu.texture(w, h, .rgba32Float, shared: true)
  var raw = [Float](repeating: 0, count: n * 4)
  var bytes = [UInt8](repeating: 0, count: n * 4)
  let region = MTLRegionMake2D(0, 0, w, h)
  for image in 0...1 {
    _ = gpu.timed { gpu.draw($0, src, "scene", SIMD4(0.53, 0, 0, 0), first: gpu.photos[image]) }
    for sigma in [12.0, 24, 36, 40, 52, 64, 80] {
      _ = gpu.timed {
        gpu.draw($0, tmp, "referenceAxis", SIMD4(Float(sigma), 0, 0, 0), first: src)
        gpu.draw($0, ref, "referenceAxis", SIMD4(Float(sigma), 1, 0, 0), first: tmp)
      }
      raw.withUnsafeMutableBytes {
        ref.getBytes($0.baseAddress!, bytesPerRow: w * 16, from: region, mipmapLevel: 0)
      }
      for method in Method.allCases {
        let op = workspace.prepare(method, sigma)
        _ = gpu.timed { op($0, src, dst) }
        bytes.withUnsafeMutableBytes {
          dst.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: region, mipmapLevel: 0)
        }
        var sum = 0.0
        var peak = 0.0
        var bias = 0.0
        for i in 0..<n {
          for c in 0..<3 {
            let e = Double(bytes[4 * i + 2 - c]) - Double(raw[4 * i + c]) * 255
            sum += abs(e)
            bias += e
            peak = max(peak, abs(e))
          }
        }
        let total = Double(n * 3)
        print(
          "photo,\(image),\(Int(sigma)),\(method.rawValue),\(number(sum/total)),\(number(peak)),\(number(bias/total))"
        )
      }
    }
  }
}
