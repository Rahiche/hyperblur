import Foundation
import Metal

// The test edge is fixed in screen space. Report changes in the error
// relative to the intended change of a normalized Gaussian.
func sweepTest(_ r: Rivals, _ name: String) {
  let gpu = r.gpu
  let src = gpu.texture(r.w, r.h, .rgba16Float)
  let dst = gpu.texture(r.w, r.h, .rgba16Float, shared: true)
  let edges = SIMD4<Float>(481.25, 515.5, 542.75, 0)
  _ = gpu.timed { gpu.draw($0, src, "stimulus", edges) }
  var bytes = [Float16](repeating: 0, count: 4 * r.w)
  var sweeps = [(48...320).map { Double($0) / 4 }]
  for s in [20.0, 24, 28, 32, 40, 48, 52] { sweeps.append([s - 0.001, s, s + 0.001]) }
  for steps in sweeps {
    var previous = [Double](repeating: 0, count: bytes.count)
    var peak = 0.0
    var location = 0.0
    var squared = 0.0
    for (k, s) in steps.enumerated() {
      let op = r.operation(name, s)
      let ref = Reference(s)
      _ = gpu.timed { op($0, src, dst) }
      bytes.withUnsafeMutableBytes {
        dst.getBytes(
          $0.baseAddress!, bytesPerRow: r.w * 8, from: MTLRegionMake2D(0, 64, r.w, 1),
          mipmapLevel: 0)
      }
      for c in 0..<3 {
        let edge = Int(edges[c])
        let t = Double(edges[c]) - Double(edge)
        for x in 0..<r.w {
          let target = (1 - t) * ref.value(x - edge, true) + t * ref.value(x - edge - 1, true)
          let i = 4 * x + c
          let e = 255 * (Double(bytes[i]) - target)
          if k > 0 {
            let d = abs(e - previous[i])
            squared += d * d
            if d > peak {
              peak = d
              location = s
            }
          }
          previous[i] = e
        }
      }
    }
    let rms = sqrt(squared / Double(3 * r.w * (steps.count - 1)))
    print(
      "sweep,\(steps.count==3 ? Int(steps[1]):0),\(name),\(number(peak)),\(location),\(number(rms))"
    )
  }
  fflush(stdout)
}

// A 1024-unit point avoids underflow dominating the tails. Use a divisible
// size so the width test is independent of uneven last-level coverage.
func lightTest(_ gpu: Engine, methods: [String] = baseNames, strengths: [Double] = targets) {
  let n = 1024
  let r = Rivals(gpu, n, n)
  let src = gpu.texture(n, n, .rgba16Float)
  let dst = gpu.texture(n, n, .rgba16Float, shared: true)
  var data = [Float16](repeating: 0, count: 4 * n * n)
  for s in strengths {
    let ref = Reference(s)
    for method in methods {
      let op = r.operation(method, s)
      var mass = 0.0
      var drift = 0.0
      var tv = 0.0
      var spread = 0.0
      var avg = 0.0
      for k in 0..<16 {
        let x = 448 + (k * 17) % 128
        let y = 448 + (k * 41) % 128
        _ = gpu.timed {
          gpu.draw($0, src, "stimulus", SIMD4(Float(x), Float(y), 0, 1024))
          op($0, src, dst)
        }
        data.withUnsafeMutableBytes {
          dst.getBytes(
            $0.baseAddress!, bytesPerRow: n * 8, from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
        }
        var m = 0.0
        var h = 0.0
        var v = 0.0
        var q = 0.0
        var l1 = 0.0
        for j in 0..<n {
          let row = ref.value(j - y)
          for i in 0..<n {
            let u = Double(data[4 * (j * n + i)]) / 1024
            if u == 0 && row == 0 { continue }
            let a = Double(i - x)
            let b = Double(j - y)
            m += u
            h += a * u
            v += b * u
            q += (a * a + b * b) * u
            l1 += abs(u - row * ref.value(i - x))
          }
        }
        precondition(m > 0 && m.isFinite)
        mass = max(mass, abs(1 - m))
        drift = max(drift, hypot(h, v) / m)
        tv = max(tv, l1 / 2)
        spread = max(spread, abs(1 - sqrt(q / (2 * m)) / s))
        avg += l1 / 32
      }
      print(
        "light,\(s),\(method),\(number(mass)),\(number(drift)),\(number(tv)),\(number(spread)),\(number(avg))"
      )
      fflush(stdout)
    }
  }
}

func imageTest(_ gpu: Engine, methods: [String] = baseNames) {
  let w = 769
  let h = 513
  let n = w * h
  let r = Rivals(gpu, w, h)
  let src = gpu.texture(w, h)
  let dst = gpu.texture(w, h, shared: true)
  let temp = gpu.texture(w, h, .rgba32Float)
  let ref = gpu.texture(w, h, .rgba32Float, shared: true)
  let high = gpu.texture(w, h, .rgba16Float, shared: true)
  var raw = [Float](repeating: 0, count: n * 4)
  var bytes = [UInt8](repeating: 0, count: n * 4)
  var half = [Float16](repeating: 0, count: n * 4)
  let region = MTLRegionMake2D(0, 0, w, h)
  for scene in 0...2 {
    _ = gpu.timed {
      gpu.draw($0, src, "scene", SIMD4(0.53, Float(scene), 0, 0), first: gpu.photos[scene % 2])
    }
    for s in targets {
      _ = gpu.timed {
        gpu.draw($0, temp, "referenceAxis", SIMD4(Float(s), 0, 0, 0), first: src)
        gpu.draw($0, ref, "referenceAxis", SIMD4(Float(s), 1, 0, 0), first: temp)
      }
      raw.withUnsafeMutableBytes {
        ref.getBytes($0.baseAddress!, bytesPerRow: w * 16, from: region, mipmapLevel: 0)
      }
      for name in methods {
        let op = r.operation(name, s)
        _ = gpu.timed {
          op($0, src, dst)
          op($0, src, high)
        }
        bytes.withUnsafeMutableBytes {
          dst.getBytes($0.baseAddress!, bytesPerRow: w * 4, from: region, mipmapLevel: 0)
        }
        half.withUnsafeMutableBytes {
          high.getBytes($0.baseAddress!, bytesPerRow: w * 8, from: region, mipmapLevel: 0)
        }
        var sum = 0.0
        var bias = 0.0
        var peak = 0.0
        var continuous = 0.0
        var sq = 0.0
        for i in 0..<n {
          for c in 0..<3 {
            let target = Double(raw[4 * i + c]) * 255
            let e = Double(bytes[4 * i + 2 - c]) - target
            sum += abs(e)
            bias += e
            peak = max(peak, abs(e))
            let f = Double(half[4 * i + c]) * 255 - target
            continuous += abs(f)
            sq += f * f
          }
        }
        let total = Double(n * 3)
        print(
          "image,\(s),\(name),\(scene),\(number(sum/total)),\(number(peak)),\(number(bias/total)),\(number(continuous/total)),\(number(sqrt(sq/total)))"
        )
      }
      fflush(stdout)
    }
  }
}
