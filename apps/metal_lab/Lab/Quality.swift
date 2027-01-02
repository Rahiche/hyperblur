import Foundation
import Metal

struct Quality: Codable {
  var method: String
  var strength: Int
  var setting: Float
  var widths: [Double] = []
  var centerError = 0.0
  var reverseStep = 0
  var rim: [Int] = []
  var rampMaxStep = 0
  var rampLostLevels = 0
  var rampReversals = 0
  var constantError = 0
  var radiusMin = 0.0
  var radiusMax = 0.0
  var fineStep = 0
  var fineTracked = 0
  var quarterStep = 0
  var fineRange = 0
  var trackedPhotoPeak = 0
  var trackedPhotoRMS = 0.0
  var trackedLightsPeak = 0
  var trackedLightsRMS = 0.0
  var alphaError = 0
}

private func code(_ x: UInt32, _ c: Int = 0) -> Int { Int((x >> (8 * c)) & 255) }
private func luminance(_ a: [UInt32], _ s: Size, _ x: Double, _ y: Double) -> Double {
  let i = Int(x)
  let j = Int(y)
  let dx = x - Double(i)
  let dy = y - Double(j)
  func row(_ k: Int) -> Double {
    let p = k * s.w + i
    return Double(code(a[p])) * (1 - dx) + Double(code(a[p + 1])) * dx
  }
  return row(j) * (1 - dy) + row(j + 1) * dy
}

func quality(_ gpu: GPU, _ url: URL) throws {
  var all = [Quality]()
  let methods: [Method] = [.hyper, .mps, .ci, .area, .short, .linear]
  let s = Size(1281, 769)
  let dst = try gpu.texture(s)
  let x0 = s.w / 2
  let y0 = s.h / 2
  var axis = [UInt32]()
  var ramp = [UInt32]()
  var rim = [UInt32]()
  for y in 0..<s.h {
    for x in 0..<s.w {
      let v = UInt32((x * 255) / (s.w - 1))
      let a: UInt32 = x >= x0 ? 255 : 0
      let b: UInt32 = y >= y0 ? 0xff00 : 0
      let c: UInt32 = x + y >= x0 + y0 ? 0xff0000 : 0
      axis.append(0xff00_0000 | a | b | c)
      ramp.append(0xff59_c000 | v)
      rim.append(x == 0 || x == s.w - 1 || y == 0 || y == s.h - 1 ? 0xffff_ffff : 0xff00_0000)
    }
  }
  let inputs = try [axis, ramp, rim].map { try gpu.upload(s, $0) }
  for strength in [16, 32, 64] {
    try autoreleasepool {
      let calibration = try calibrate(gpu, .hd, Float(strength), methods)
      let ops = try calibration.map { try gpu.operation($0.method, s, $0.setting) }
      var scores = calibration.map {
        Quality(method: $0.method.rawValue, strength: strength, setting: $0.setting)
      }
      var disk = [UInt32](repeating: 0, count: s.w * s.h)
      let dx = x0 + 3
      let dy = y0 - 5
      for y in 0..<s.h {
        for x in 0..<s.w where (x - dx) * (x - dx) + (y - dy) * (y - dy) <= strength * strength {
          disk[y * s.w + x] = 0xff00_7fff
        }
      }
      let spot = try gpu.upload(s, disk)
      for (i, op) in ops.enumerated() {
        try autoreleasepool {
          var q = scores[i]
          let a = try gpu.run(op, inputs[0], dst)
          let lines = [
            (0..<s.w).map { code(a[y0 * s.w + $0]) },
            (0..<s.h).map { code(a[$0 * s.w + x0], 1) },
            (-y0...y0).map { code(a[(y0 + $0) * s.w + x0 + $0], 2) },
          ]
          for (j, line) in lines.enumerated() {
            let f = line.map(Double.init)
            q.widths.append(try width1090(f) * (j == 2 ? sqrt(2.0) : 1))
            let center = try crossing(f, 127.5)
            q.centerError = max(
              q.centerError, abs(center - Double(f.count / 2) - (j == 2 ? 0.25 : 0)))
            q.reverseStep = max(q.reverseStep, zip(line, line.dropFirst()).map(-).max()!)
          }
          let b = try gpu.run(op, inputs[1], dst)
          let row = b[(y0 * s.w)..<((y0 + 1) * s.w)].map { code($0) }
          q.rampLostLevels = row.max()! - row.min()! + 1 - Set(row).count
          for (u, v) in zip(row, row.dropFirst()) {
            q.rampMaxStep = max(q.rampMaxStep, abs(u - v))
            if v < u { q.rampReversals += 1 }
          }
          for px in b {
            q.constantError = max(
              q.constantError, abs(code(px, 1) - 192), abs(code(px, 2) - 89), 255 - code(px, 3))
          }
          let edge = try gpu.run(op, inputs[2], dst)
          q.rim = [y0 * s.w, y0 * s.w + s.w - 1, x0, (s.h - 1) * s.w + x0, y0 * s.w + x0].map {
            code(edge[$0])
          }
          let d = try gpu.run(op, spot, dst)
          for px in d {
            q.alphaError = max(
              q.alphaError, abs(code(px) - code(px, 3)), code(px, 1) - code(px, 3), code(px, 2))
          }
          // Half-height contour of an isolated, off-grid colored disc.
          let mid = Double(code(d[dy * s.w + dx])) / 2
          var radii = [Double]()
          for angle in 0..<72 {
            let t = Double(angle) * Double.pi / 36
            let path = (0...strength * 3).map { j in
              -luminance(d, s, Double(dx) + cos(t) * Double(j), Double(dy) + sin(t) * Double(j))
            }
            radii.append(try crossing(path, -mid) - 0.5)
          }
          q.radiusMin = radii.min()!
          q.radiusMax = radii.max()!
          scores[i] = q
        }
      }
      try finePatterns(gpu, strength, calibration, &scores)
      for scene in [Scene.tokyo, .lights] {
        try tracked(gpu, s, dst, ops, scene, strength, &scores)
      }
      for q in scores {
        print(
          strength, q.method, "axes", q.widths.map { format($0, 1) }, "rim", q.rim,
          "round", format(100 * (q.radiusMax / q.radiusMin - 1), 1),
          "flicker", q.fineStep, q.fineTracked, q.quarterStep, q.fineRange,
          "photo", q.trackedPhotoPeak, format(q.trackedPhotoRMS),
          "lights", q.trackedLightsPeak, format(q.trackedLightsRMS),
          "ramp", q.rampMaxStep, q.rampReversals, q.rampLostLevels, "flat", q.constantError)
      }
      fflush(stdout)
      all += scores
    }
  }
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
  try encoder.encode(all).write(to: url, options: .atomic)
}

// Generate finely spaced, exactly periodic gratings. A passband leak can
// produce a visible low-frequency beat even if adjacent frames look similar.
private func finePatterns(
  _ gpu: GPU, _ strength: Int, _ matches: [Match], _ scores: inout [Quality]
) throws {
  let s = Size(1280, 320)
  let dst = try gpu.texture(s)
  let ops = try matches.map { try gpu.operation($0.method, s, $0.setting) }
  let margin = 4 * strength + 8
  let n = s.w - 2 * margin
  for group in 0..<3 {
    var masks = [UInt32]()
    for i in 0..<(s.w + 33) {
      func wave(_ period: Double) -> UInt32 {
        UInt32((127.5 + 127.5 * sin(2 * Double.pi * Double(i) / period)).rounded())
      }
      let b: UInt32
      let g: UInt32
      let r: UInt32
      switch group {
      case 0:
        b = wave(3.85)
        g = wave(4.15)
        r = wave(7.5)
      case 1:
        b = wave(8.5)
        g = wave(2.04)
        r = wave(15.5)
      default:
        b = i % 7 < 3 ? 255 : 0
        g = i % 16 == 0 ? 255 : 0
        r = i % 2 == 0 ? 255 : 0
      }
      masks.append(0xff00_0000 | (r << 16) | (g << 8) | b)
    }
    var prev = [[UInt32]](repeating: [], count: ops.count)
    var whole = prev
    var lo = [[Int]](repeating: [255, 255, 255], count: ops.count)
    var hi = [[Int]](repeating: [0, 0, 0], count: ops.count)
    // First 8 pixels in quarter increments. Continue through a 32px cell.
    for shift in Array(0...32) + Array(stride(from: 36, through: 128, by: 4)) {
      try autoreleasepool {
        let k = shift / 4
        let frac = shift % 4
        var row = [UInt32]()
        for x in 0..<s.w {
          var sample: UInt32 = 0xff00_0000
          for j in 0..<3 {
            let v = code(masks[x + k], j) * (4 - frac) + code(masks[x + k + 1], j) * frac
            sample |= UInt32((v + 2) / 4) << (8 * j)
          }
          row.append(sample)
        }
        let src = try gpu.upload(s, Array(repeating: row, count: s.h).flatMap { $0 })
        for (i, op) in ops.enumerated() {
          let px = try gpu.run(op, src, dst)
          let begin = (s.h / 2) * s.w + margin
          let line = Array(px[begin...begin + n])
          var q = scores[i]
          for x in 0..<n {
            for j in 0..<3 {
              let v = code(line[x], j)
              if shift > 0 && shift <= 32 {
                q.quarterStep = max(q.quarterStep, abs(v - code(prev[i][x], j)))
              }
              if frac == 0 {
                lo[i][j] = min(lo[i][j], v)
                hi[i][j] = max(hi[i][j], v)
                q.fineRange = max(q.fineRange, hi[i][j] - lo[i][j])
                if shift > 0 {
                  q.fineStep = max(q.fineStep, abs(v - code(whole[i][x], j)))
                  q.fineTracked = max(q.fineTracked, abs(v - code(whole[i][x + 1], j)))
                }
              }
            }
          }
          scores[i] = q
          if frac == 0 { whole[i] = line }
          prev[i] = line
        }
      }
    }
  }
}

// Follow the same source pixels as they cross knots. No Gaussian target.
private func tracked(
  _ gpu: GPU, _ s: Size, _ dst: MTLTexture, _ ops: [Operation],
  _ scene: Scene, _ strength: Int, _ scores: inout [Quality]
) throws {
  let base = try scene.pixels(s)
  let m = 4 * strength + 2
  var prev = [[UInt32]](repeating: [], count: ops.count)
  var total = [Double](repeating: 0, count: ops.count)
  var count = 0.0
  for k in 0...32 {
    try autoreleasepool {
      let src = try gpu.upload(s, Array(base.dropFirst(k)) + Array(base.prefix(k)))
      for (i, op) in ops.enumerated() {
        let a = try gpu.run(op, src, dst)
        if k > 0 {
          var peak = 0
          var sum = 0.0
          for y in stride(from: m, to: s.h - m, by: 3) {
            for x in stride(from: m, to: s.w - m - 32, by: 3) {
              let j = y * s.w + x
              for c in 0..<3 {
                let d = abs(code(a[j], c) - code(prev[i][j + 1], c))
                peak = max(peak, d)
                sum += Double(d * d)
                if i == 0 { count += 1 }
              }
            }
          }
          total[i] += sum
          if scene == .tokyo {
            scores[i].trackedPhotoPeak = max(scores[i].trackedPhotoPeak, peak)
          } else {
            scores[i].trackedLightsPeak = max(scores[i].trackedLightsPeak, peak)
          }
        }
        prev[i] = a
      }
    }
  }
  for i in ops.indices {
    let rms = sqrt(total[i] / count)
    if scene == .tokyo { scores[i].trackedPhotoRMS = rms } else { scores[i].trackedLightsRMS = rms }
  }
}
