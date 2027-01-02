import Foundation

// Expand the CPU's paired taps independently of the shader. Treat an input
// sample on the 8px grid as a delta. Interior, ideal linear sampling only.
func row(_ plan: Bridge, pixel: Int) -> [Double] {
  let count = Int(plan.packet[0].x.bitPattern)
  precondition((1...32).contains(count))
  var w = [Double](repeating: 0, count: 161)
  func filter(_ k: Int, _ weight: Double) {
    let phase = plan.coarse ? 0 : k & 1
    for j in 0..<count {
      let tap = plan.packet[2 + phase * 32 + j]
      let i = Int(floor(tap.x))
      let t = Double(tap.x) - Double(i)
      for l in 0...1 {
        let amount = weight * Double(tap.y) * (l == 0 ? 1 - t : t)
        let p = k + i + l
        if plan.coarse {
          for (a, b) in Bridge.reduce.enumerated() { w[80 + 2 * p + a - 2] += b * amount }
        } else {
          w[80 + p] += amount
        }
      }
    }
  }
  func knot(_ k: Int, _ weight: Double) {
    if !plan.coarse {
      filter(k, weight)
      return
    }
    if k & 1 == 0 {
      filter(k / 2 - 1, 0.125 * weight)
      filter(k / 2, 0.75 * weight)
      filter(k / 2 + 1, 0.125 * weight)
    } else {
      filter(k >> 1, 0.5 * weight)
      filter((k >> 1) + 1, 0.5 * weight)
    }
  }
  let step = plan.smooth > 0 ? 4 : 8
  let x = (Double(pixel) + 0.5) / Double(step)
  for k in Int(x)...Int(x) + 1 {
    let u = 1 - abs(x - Double(k))
    if step == 8 {
      knot(k, u)
    } else if k & 1 == 0 {
      let v = Double(plan.smooth) / 8
      knot(k / 2 - 1, u * v)
      knot(k / 2, u * (1 - 2 * v))
      knot(k / 2 + 1, u * v)
    } else {
      knot(k / 2, u / 2)
      knot(k / 2 + 1, u / 2)
    }
  }
  return w
}

@main struct CheckBridge {
  static func main() {
    for balanced in [false, true] { evaluate(balanced) }
  }
  static func evaluate(_ balanced: Bool) {
    print(balanced ? "balanced" : "baseline")
    let i = balanced ? 107.0 / 256 : 5.0 / 12
    let o = balanced ? 65.0 / 256 : 1.0 / 4
    let masks = [(1 - i) * 3 / 8, i * 3 / 8, (1 - o) / 8, o / 8]
    precondition(abs(masks[0] + masks[3] - 0.25) < 1e-12)
    precondition(abs(masks[1] + masks[2] - 0.25) < 1e-12)
    var intake = 12.0
    for j in masks.indices {
      let x = Double(j) + 0.5
      intake += 2 * masks[j] * x * x
    }
    print("input variance", intake)
    var mass = 0.0
    var centroid = 0.0
    var spread = 0.0
    for k in 1200...8000 {
      let s = Double(k) / 100
      let p = Bridge(s, balanced: balanced)
      var variance = 0.0
      for x in 0..<16 {
        let w = row(p, pixel: x)
        var m = 0.0
        var c = 0.0
        for (i, a) in w.enumerated() {
          precondition(a >= 0 && a.isFinite)
          let d = Double(8 * (i - 80) - x) - 0.5
          m += a
          c += a * d
          variance += a * d * d / 16
        }
        mass = max(mass, abs(m - 1))
        centroid = max(centroid, abs(c))
      }
      spread = max(spread, abs(sqrt(variance + intake) - s))
    }
    print("max DC, centroid px, average-variance sigma px errors", mass, centroid, spread)
    precondition(mass < 1e-6 && centroid < 1e-4 && spread < 1e-4)
    for cut in [false, true] {
      for s in [20.0, 28] {
        var worst = 0.0
        for i in 0..<16 {
          let a = row(Bridge(s - 1e-7, cut: cut, balanced: balanced), pixel: i)
          let b = row(Bridge(s + 1e-7, cut: cut, balanced: balanced), pixel: i)
          worst = max(worst, zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) })
        }
        print(cut ? "cut" : "bridge", s, "maximum row L1", worst)
        if cut && s == 28 { precondition(worst > 1e-5) } else { precondition(worst < 1e-5) }
      }
    }
  }
}
