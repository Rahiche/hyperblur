import Foundation

// Fold a future decimation into today's FIR. Coordinates below are in 8px cells.
// The two axes independently use the same plan, including the transition.
struct FoldPlan {
  static let restriction = [1.0, 4, 10, 20, 31, 40, 44, 40, 31, 20, 10, 4, 1].map { $0 / 256 }
  static let pitch = 32  // float2 pairs per phase
  let coarse, wide: Bool
  let refine: Float
  let pairs: [SIMD2<Float>]
  let count: Int

  static func ramp(_ x: Double) -> Double {
    let t = min(1, max(0, x))
    return t * t * (3 - 2 * t)
  }

  // Exponential family projection. Match center and variance separately for
  // each fractional center. Positive weights remain pairable by the sampler.
  static func gaussian(_ center: Double, _ variance: Double, _ radius: Int) -> [Double] {
    let scale = sqrt(variance)
    let z = (-radius..<radius).map { (Double($0) - center) / scale }
    var a = 0.0
    var b = -0.5
    var w = z
    for _ in 0..<5 {
      var total = 0.0
      var m1 = 0.0
      var m2 = 0.0
      var m3 = 0.0
      var m4 = 0.0
      for i in z.indices {
        let x = z[i]
        let y = x * x
        // C1 taper makes changes of the finite support continuous.
        let v = exp(a * x + b * y) * ramp((4.5 - abs(x)) * 2)
        w[i] = v
        total += v
        m1 += v * x
        m2 += v * y
        m3 += v * x * y
        m4 += v * y * y
      }
      m1 /= total
      m2 /= total
      m3 /= total
      m4 /= total
      for i in w.indices { w[i] /= total }
      if abs(m1) + abs(m2 - 1) < 1e-12 { break }
      let u = m2 - m1 * m1
      let v = m3 - m1 * m2
      let t = m4 - m2 * m2
      let det = u * t - v * v
      a -= (t * m1 - v * (m2 - 1)) / det
      b -= (u * (m2 - 1) - v * m1) / det
    }
    return w
  }

  init(_ sigma: Double) {
    precondition((12...80).contains(sigma))
    coarse = sigma >= 40
    wide = sigma >= 52
    let thinning = Self.ramp((sigma - 40) / 12)
    let blend = Self.ramp((sigma - 32) / 8)
    let smooth = 1 - Self.ramp((sigma - 18) / 6)
    refine = Float(smooth)
    // Variances in pixels² of intake, binomial, linear expansion and
    // the even-knot subdivision correction. Pixel centers are half integers.
    let intake = 14.75
    let residual = (sigma * sigma - intake - 10.75 - 8 * smooth - 32 * thinning) / 64
    var result = [SIMD2<Float>](repeating: .zero, count: 4 * Self.pitch)
    var longest = 0
    let fine = coarse ? [] : Self.gaussian(0, residual, 32)
    for phase in 0..<4 {
      var row = fine
      if blend > 0 {
        let wide = Self.gaussian(Double(phase) / 4, (residual - 5) / 16, 14)
        if coarse {
          row = wide
          // Fold linear prediction of odd knots into the phase rows
          // before skipping those knots altogether.
          if phase % 2 == 1 && thinning > 0 {
            let left = Self.gaussian(Double(phase - 1) / 4, (residual - 5) / 16, 14)
            let right = Self.gaussian(Double(phase + 1) / 4, (residual - 5) / 16, 14)
            for i in row.indices {
              row[i] += thinning * (0.5 * (left[i] + right[i]) - row[i])
            }
          }
        } else {
          // Expand just the coefficients, never a second image.
          for i in row.indices { row[i] *= 1 - blend }
          for (i, w) in wide.enumerated() where w > 0 {
            for (j, r) in Self.restriction.enumerated() {
              row[32 + 4 * (i - 14) - phase + j - 6] += blend * w * r
            }
          }
        }
      }
      var n = 0
      for i in stride(from: 0, to: row.count, by: 2) {
        let weight = row[i] + row[i + 1]
        if weight == 0 { continue }
        result[phase * Self.pitch + n] = SIMD2(
          Float(i - row.count / 2) + Float(row[i + 1] / weight), Float(weight))
        n += 1
      }
      longest = max(longest, n)
    }
    pairs = result
    count = longest
  }
}
