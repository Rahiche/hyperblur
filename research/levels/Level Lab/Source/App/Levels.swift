import Foundation
import Metal

// Numerators in units of 2^-57 from the checked storage tables.
// Seven: second moments of the r9-c4 log7 proposals. Six: threshold.json, key 8191.
// Only the positions are used. The kernels below are recomputed at those moments.
enum Knots {
  static let seven: [Int64] = [
    288_230_376_151_711_744, 383_559_683_547_332_608, 506_912_243_800_080_384,
    666_533_569_484_554_240, 873_077_928_273_903_616, 1_140_346_527_558_926_336,
    1_486_187_877_032_263_680,
  ]
  static let six: [Int64] = [
    288_230_376_151_711_744, 402_125_246_954_139_253, 564_579_374_469_099_472,
    779_170_070_444_464_800, 1_073_328_347_250_166_344, 1_486_187_877_032_263_680,
  ]
  static func positions(_ count: Int) -> [Double] {
    (count == 7 ? seven : six).map { Double($0) / 144115188075855872.0 }
  }
  static func taps(_ v: Double) -> [Double] {
    var lo = -1.0
    var hi = 0.0
    var q = [Double](repeating: 0, count: 19)
    for _ in 0..<72 {
      let a = (lo + hi) * 0.5
      var mass = [Double](repeating: 0, count: 4)
      for i in 0..<19 {
        q[i] = exp(a * Double((i - 9) * (i - 9)))
        mass[i % 4] += q[i]
      }
      var m = 0.0
      for i in 0..<19 {
        q[i] /= 4 * mass[i % 4]
        m += q[i] * Double((i - 9) * (i - 9))
      }
      if m < v { lo = a } else { hi = a }
    }
    return q
  }
}

enum Version: Int, CaseIterable {
  case baseline, compact, control, invalid
  var count: Int { self == .baseline || self == .control ? 7 : 6 }
  var bits: Int { self == .baseline || self == .invalid ? 12 : 13 }
  var title: String { "\(bits)-bit · \(count) levels" }
  var m: Int { (1 << bits) - 1 }
  var knots: [Double] { Knots.positions(count) }
  var params: [Float] {
    var k = knots.map(Float.init)
    if k.count == 6 { k.append(20) }
    var a = [Float(count), Float(m)] + k
    for v in knots { a += Knots.taps(v)[9...].map(Float.init) }
    return a
  }
}

struct Setting: Equatable {
  let width, scale: Int
  let fp32: Bool
  var height: Int { width * 9 / 16 }
  var w: Int { (width + scale - 1) / scale }
  var h: Int { (height + scale - 1) / scale }
  var format: MTLPixelFormat { fp32 ? .rgba32Float : .rgba16Float }
  var label: String { "\(width == 3840 ? "4K" : "1080p") · \(w)×\(h) · \(fp32 ? "FP32" : "FP16")" }
  var id: String { "\(width)-\(scale)-\(fp32 ? 32 : 16)" }
  var batch: Int { scale == 32 ? 24 : (scale == 8 ? (width == 3840 ? 3 : 6) : 1) }
  static let presets = [
    Setting(width: 3840, scale: 32, fp32: true), Setting(width: 3840, scale: 8, fp32: true),
    Setting(width: 3840, scale: 8, fp32: false), Setting(width: 3840, scale: 4, fp32: false),
    Setting(width: 1920, scale: 8, fp32: false), Setting(width: 3840, scale: 32, fp32: false),
  ]
}

struct Pose {
  var pan: SIMD4<Float>
  var band: SIMD4<Float>
  init(_ time: Double, focus: SIMD2<Float>? = nil, photo: Int = 0) {
    let t = Float(time) * 0.45
    pan = SIMD4(sin(t), cos(t * 0.81), photo == 0 ? (1 - cos(t * 0.58)) * 0.5 : Float(photo - 1), 0)
    band = SIMD4(focus?.x ?? (0.5 + 0.17 * sin(t * 1.2)), focus?.y ?? (0.18 * cos(t)), 0, 0)
  }
}
func fmt(_ x: Double, _ n: Int = 3) -> String { String(format: "%.*f", n, x) }
func memory(_ n: Int) -> String {
  if n >= 1 << 20 { return fmt(Double(n) / 1_048_576, 2) + " MiB" }
  return fmt(Double(n) / 1024, 1) + " KiB"
}
func median(_ a: [Double]) -> Double {
  guard !a.isEmpty else { return .nan }
  let x = a.sorted()
  return (x[(x.count - 1) / 2] + x[x.count / 2]) / 2
}
