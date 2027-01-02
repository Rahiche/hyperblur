import Foundation
import Metal

func crossing(_ v: [Double], _ level: Double) throws -> Double {
  guard let i = v.firstIndex(where: { $0 >= level }), i > 0 else { throw Failure.edge }
  return Double(i) - 0.5 + (level - v[i - 1]) / (v[i] - v[i - 1])
}
func width1090(_ v: [Double]) throws -> Double {
  try crossing(v, 229.5) - crossing(v, 25.5)
}

// Four cuts at different offsets from the grid. Keep the cuts separated
// vertically and read only their centers. The benchmark uses 1080p or larger.
func edgeInput(_ s: Size) -> [UInt32] {
  var a = [UInt32](repeating: 0xff00_0000, count: s.w * s.h)
  for y in 0..<s.h {
    let start = s.w / 2 + [0, 3, 5, 7][4 * y / s.h]
    for x in start..<s.w { a[y * s.w + x] = 0xffff_ffff }
  }
  return a
}

func widths(_ s: Size, _ pixels: [UInt32]) throws -> [Double] {
  try (0..<4).map { i in
    let y = (2 * i + 1) * s.h / 8
    return try width1090(pixels[y * s.w..<(y + 1) * s.w].map { Double($0 & 255) })
  }
}

struct Match {
  let method: Method
  let setting: Float
  let widths: [Double]
  let operation: Operation
  var spread: Double { widths.reduce(0, +) / Double(widths.count) }
}

func calibrate(_ gpu: GPU, _ s: Size, _ r: Float, _ methods: [Method]) throws -> [Match] {
  let edge = try gpu.upload(s, edgeInput(s))
  let out = try gpu.texture(s)
  let target = Double(r) * 2.563103
  return try methods.map { m in
    var setting = m == .box ? r * 3.2 : m == .tent ? r * 4.64 : r
    var best: Match?
    for _ in 0..<4 {
      if m == .box || m == .tent { setting = Float(Int(setting) | 1) }
      let op = try gpu.operation(m, s, setting)
      let values = try widths(s, gpu.run(op, edge, out))
      let trial = Match(method: m, setting: setting, widths: values, operation: op)
      if best == nil || abs(trial.spread - target) < abs(best!.spread - target) { best = trial }
      if abs(trial.spread - target) / target < 0.007 { break }
      setting *= Float(target / trial.spread)
      if ![Method.mps, .ci, .ciHalf, .box, .tent].contains(m) {
        setting = min(80, max(12, setting))
      }
    }
    return best!
  }
}

/// Run with MTL_DEBUG_LAYER=1 to validate dispatches independently from timing.
func smokeTest(_ gpu: GPU) throws {
  for size in [Size(1, 1), Size(17, 31), Size(127, 91), Size(257, 63)] {
    let count = size.w * size.h
    let dst = try gpu.texture(size)
    for strength: Float in [12, 16, 23.99, 24, 32, 48, 64, 80] {
      let plan = try gpu.engine.plan(width: size.w, height: size.h, strength: strength)
      for color: UInt32 in [0x0000_0000, 0x8043_221c, 0xff12_34fe, 0xffff_ffff] {
        let expected = [UInt32](repeating: color, count: count)
        let src = try gpu.upload(size, expected)
        let actual = try gpu.run({ try plan.encode($0, from: $1, to: $2) }, src, dst)
        guard actual == expected else { throw Failure.image }
      }
    }
  }
  for r: Float in [-1, 0, 11, 81, .nan, .infinity] {
    do {
      _ = try gpu.engine.plan(width: 16, height: 16, strength: r)
      throw Failure.invalidArgument
    } catch HyperBlurError.invalidStrength {}
  }
  do {
    _ = try gpu.engine.plan(width: 0, height: 100, strength: 20)
    throw Failure.invalidArgument
  } catch HyperBlurError.invalidSize {}
  let tex = try gpu.texture(Size(8, 8))
  let wrong = try gpu.texture(Size(7, 8))
  let plan = try gpu.engine.plan(width: 8, height: 8, strength: 16)
  for dest in [tex, wrong] {
    do {
      try gpu.finish(gpu.submit { try plan.encode($0, from: tex, to: dest) })
      throw Failure.invalidArgument
    } catch HyperBlurError.incompatibleTexture {}
  }
  print(
    "Passed 128 uniform images, 6 invalid strengths, zero width, alias and wrong-size rejection.")
}
