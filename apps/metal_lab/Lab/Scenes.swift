import Foundation

enum Scene: String, CaseIterable {
  case tokyo = "Tokyo"
  case alpine = "Alpine"
  case lights = "Lights"
  case test = "Patterns"
  case custom = "My image"
  func pixels(_ s: Size, shift: Double = 0, url: URL? = nil) throws -> [UInt32] {
    switch self {
    case .tokyo: return try photo(sampleURL("tokyo_neon"), s, shift: shift)
    case .alpine: return try photo(sampleURL("alpine_golden"), s, shift: shift)
    case .custom:
      guard let url else { throw Failure.image }
      return try photo(url, s, shift: shift)
    case .lights:
      return try bitmap(s) { c in
        c.setFillColor(red: 0.027, green: 0.037, blue: 0.10, alpha: 1)
        c.fill(s.rect)
        let colors: [(CGFloat, CGFloat, CGFloat)] = [
          (1, 0.38, 0.1), (1, 0.14, 0.37), (0.2, 0.93, 0.95),
          (0.42, 0.28, 1), (0.99, 0.84, 0.46), (0.95, 0.96, 1),
        ]
        var rng = Generator(state: 947)
        for i in 0..<100 {
          let x = Double(rng.next() % UInt64(s.w)) + shift
          let y = Double(rng.next() % UInt64(s.h))
          let size = i % 6 == 0 ? 0.095 : (i % 3 == 0 ? 0.036 : 0.009)
          let r = size * Double(s.h)
          let color = colors[Int(rng.next() % 6)]
          c.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 0.9)
          c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        }
      }
    case .test:
      var data = [UInt32](repeating: 0xff00_0000, count: s.w * s.h)
      for y in 0..<s.h {
        for x in 0..<s.w {
          let u = x - Int(shift)
          let v: Int
          switch (y * 2 / s.h) * 3 + (x * 3 / s.w) {
          case 0: v = ((u ^ y) & 1) * 255
          case 1: v = (u + y) % 7 < 3 ? 255 : 0
          case 2: v = (u * 4) % 31 < 15 ? 255 : 0
          case 3: v = Int(255.0 * Double(x * 3) / Double(s.w))
          case 4: v = (u / 32 + y / 32) & 1 == 0 ? 255 : 0
          default:
            v =
              (u - 5 * s.w / 6) * (u - 5 * s.w / 6) + (y - 3 * s.h / 4) * (y - 3 * s.h / 4) < s.h
                * s.h / 45 ? 255 : 0
          }
          data[y * s.w + x] |= UInt32(v) * 65793
        }
      }
      return data
    }
  }
}

struct Generator: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return state ^ (state >> 31)
  }
}
