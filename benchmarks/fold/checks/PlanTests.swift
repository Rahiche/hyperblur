import Foundation

// Re-expand the float sampler packet in double precision onto the 8px
// lattice. Include the actual restriction, refinement and expansion masks.
func weights(_ plan: FoldPlan, pixel: Int) -> [Double] {
  var result = [Double](repeating: 0, count: 161)
  func knot(_ k: Int, _ scale: Double) {
    let phase = k & 3
    for j in 0..<plan.count {
      let tap = plan.pairs[FoldPlan.pitch * phase + j]
      let lo = Int(floor(tap.x))
      let t = Double(tap.x) - Double(lo)
      for j in 0...1 {
        let v = scale * Double(tap.y) * (j == 0 ? 1 - t : t)
        if plan.coarse {
          for (r, a) in FoldPlan.restriction.enumerated() {
            result[80 + k - phase + 4 * (lo + j) + r - 6] += a * v
          }
        } else {
          result[80 + k + lo + j] += v
        }
      }
    }
  }
  let step = plan.wide ? 16 : plan.refine > 0 ? 4 : 8
  let u = (Double(pixel) + 0.5) / Double(step)
  for j in 0...1 {
    let i = Int(u) + j
    let w = 1 - abs(Double(i) - u)
    if step > 4 {
      knot(i * step / 8, w)
      continue
    }
    if i % 2 == 1 {
      knot(i / 2, 0.5 * w)
      knot(i / 2 + 1, 0.5 * w)
    } else {
      let a = Double(plan.refine) * 0.125
      knot(i / 2 - 1, w * a)
      knot(i / 2, w * (1 - 2 * a))
      knot(i / 2 + 1, w * a)
    }
  }
  return result
}

@main
struct Checks {
  static func main() {
    var worstMass = 0.0
    var worstCenter = 0.0
    var worstSpread = 0.0
    for s in 1200...8000 {
      let sigma = Double(s) / 100
      let plan = FoldPlan(sigma)
      precondition((1...FoldPlan.pitch).contains(plan.count))
      var variance = 0.0
      for x in 0..<32 {
        let w = weights(plan, pixel: x)
        var mass = 0.0
        var center = 0.0
        for (i, v) in w.enumerated() {
          precondition(v >= 0 && v.isFinite)
          let d = Double((i - 80) * 8 - x) - 0.5
          mass += v
          center += v * d
          variance += v * d * d / 32
        }
        worstMass = max(worstMass, abs(1 - mass))
        worstCenter = max(worstCenter, abs(center))
      }
      worstSpread = max(worstSpread, abs(sqrt(variance + 14.75) - sigma))
    }
    print(
      "max DC, centroid px, phase-averaged sigma px errors", worstMass, worstCenter, worstSpread)
    precondition(worstMass < 1e-6 && worstCenter < 1e-4 && worstSpread < 1e-4)
    for s in [18.0, 24, 32, 40, 52] {
      var peak = 0.0
      for x in 0..<32 {
        let a = weights(FoldPlan(s - 1e-7), pixel: x)
        let b = weights(FoldPlan(s + 1e-7), pixel: x)
        peak = max(peak, zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) })
      }
      print("sigma", s, "max row L1 across switch", peak)
      precondition(peak < 1e-5)
    }
  }
}
