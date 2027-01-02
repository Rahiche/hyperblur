import Foundation

// Simultaneous change of analysis and synthesis grids. Before the switch,
// express both sides of S G R on the 8px grid and fold into one FIR per parity.
// After the switch, execute exactly those factors. All coordinates in 8px units.
struct Bridge {
  let coarse: Bool
  let smooth: Float
  let packet: [SIMD2<Float>]
  static let reduce = [1.0, 4, 6, 4, 1].map { $0 / 16 }
  static let expand = [[0.125, 0.75, 0.125], [0, 0.5, 0.5]]

  init(_ sigma: Double, cut: Bool = false, balanced: Bool = false, direct: Bool = false) {
    precondition((12...80).contains(sigma))
    coarse = sigma >= 28
    let fade = cut ? (coarse ? 1.0 : 0.0) : FoldPlan.ramp((sigma - 20) / 8)
    let refinement = 1 - FoldPlan.ramp((sigma - 20) / 8)
    smooth = Float(refinement)
    let intake = direct ? 10.76953125 : balanced ? 14.7578125 : 14.75
    let v = (sigma * sigma - intake - 10.75 - 8 * refinement) / 64
    var taps = [SIMD2<Float>](repeating: .zero, count: 130)
    let fine = coarse ? [] : FoldPlan.gaussian(0, v, 24)
    let low = fade > 0 ? FoldPlan.gaussian(0, (v - 2) / 4, 24) : []
    var count = 0
    for parity in 0..<(coarse ? 1 : 2) {
      var row = coarse ? low : fine
      if !coarse && fade > 0 {
        for i in row.indices { row[i] *= 1 - fade }
        for (i, g) in low.enumerated() where g > 0 {
          for (j, b) in Self.expand[parity].enumerated() where b > 0 {
            for (k, a) in Self.reduce.enumerated() {
              let index = 24 + 2 * (i - 24 + j - 1) + k - 2 - parity
              row[index] += fade * b * g * a
            }
          }
        }
      }
      var n = 0
      for i in stride(from: 0, to: row.count, by: 2) {
        let w = row[i] + row[i + 1]
        if w > 0 {
          taps[2 + 32 * parity + n] = SIMD2(Float(i - 24) + Float(row[i + 1] / w), Float(w))
          n += 1
        }
      }
      count = max(count, n)
    }
    taps[0] = SIMD2(Float(bitPattern: UInt32(count)), Float(bitPattern: coarse ? 1 : 0))
    taps[1] = SIMD2(smooth, coarse || smooth == 0 ? 0.125 : 0.25)
    packet = taps
  }
}
