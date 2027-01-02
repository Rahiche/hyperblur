import Foundation
import simd

/// Centers are normalized to the viewport. Radii scale with the short edge.
struct Field {
  struct Drop {
    var home: SIMD2<Float>
    var radius: Float
    var phase: Float
    var speed: Float
    var birth: Double
  }
  private(set) var drops = [Drop]()
  private var held: Int?
  private var delta = SIMD2<Float>.zero
  private var state: UInt32 = 3167

  init() { reset(24) }

  private mutating func random() -> Float {
    state = state &* 1_664_525 &+ 1_013_904_223
    return Float(state >> 8) / 16_777_216
  }

  mutating func reset(_ count: Int, time: Double? = nil) {
    let existing = drops
    held = nil
    state = 3167
    drops.removeAll(keepingCapacity: true)
    // Frame the action in the middle of the film. Keep the biggest pairs
    // close enough to form a shared rim as they drift past each other.
    let anchors: [SIMD3<Float>] = [
      .init(0.16, 0.45, 0.131), .init(0.266, 0.435, 0.086),
      .init(0.755, 0.39, 0.146), .init(0.817, 0.535, 0.093),
      .init(0.545, 0.765, 0.091), .init(0.922, 0.705, 0.076),
      .init(0.117, 0.74, 0.072), .init(0.875, 0.251, 0.057),
      .init(0.35, 0.235, 0.065), .init(0.321, 0.702, 0.067),
    ]
    for i in 0..<count {
      let center: SIMD2<Float>
      let r: Float
      if i < anchors.count {
        center = SIMD2(anchors[i].x, anchors[i].y)
        r = anchors[i].z * (count == 100 ? 0.69 : 1)
      } else {
        center = SIMD2(random(), 0.13 + random() * 0.75)
        r = (0.021 + pow(random(), 1.6) * 0.046) * (count == 100 ? 0.86 : 1)
      }
      let phase = random() * 6.28
      let speed = 0.54 + random() * 0.54
      if i < existing.count && count > existing.count {
        var retained = existing[i]
        retained.radius = min(retained.radius, r)
        drops.append(retained)
      } else {
        drops.append(Drop(home: center, radius: r, phase: phase, speed: speed, birth: time ?? -1))
      }
    }
  }

  private func drift(_ d: Drop, _ t: Double) -> SIMD2<Float> {
    let f = Float(t) * d.speed
    return SIMD2(
      0.052 * sin(f + d.phase) + 0.017 * cos(1.61 * f + d.phase),
      0.075 * cos(0.85 * f + d.phase) + 0.033 * sin(1.28 * f - d.phase))
  }

  func layout(_ time: Double, _ size: SIMD2<Float>) -> [SIMD4<Float>] {
    let scale = min(size.x, size.y)
    return drops.map { d in
      let center = (d.home + drift(d, time)) * size
      let age = Float(time - d.birth)
      let grow: Float = d.birth < 0 ? 1 : 1 - exp(-10 * max(0, age)) * cos(13 * age)
      let radius = max(1, scale * d.radius * grow * (1 + 0.036 * sin(1.2 * Float(time) + d.phase)))
      return SIMD4(center.x, center.y, radius, 1 / radius)
    }
  }

  mutating func begin(_ point: SIMD2<Float>, time: Double, size: SIMD2<Float>, animate: Bool = true)
  {
    let circles = layout(time, size)
    let hits = circles.indices.filter {
      simd_distance(point * size, circles[$0].xy) < circles[$0].z
    }
    if let i = hits.min(by: {
      simd_distance(point * size, circles[$0].xy) * circles[$0].w < simd_distance(
        point * size, circles[$1].xy) * circles[$1].w
    }) {
      held = i
      delta = circles[i].xy / size - point
    } else {
      if drops.count == 100 { drops.removeLast() }
      let p = random() * 6.28
      var d = Drop(home: point, radius: 0.089, phase: p, speed: 0.81, birth: animate ? time : -1)
      d.home -= drift(d, time)
      drops.append(d)
      held = drops.count - 1
      delta = .zero
    }
  }

  mutating func drag(_ p: SIMD2<Float>, time: Double) {
    guard let i = held else { return }
    drops[i].home =
      simd_clamp(p + delta, SIMD2(repeating: 0), SIMD2(repeating: 1)) - drift(drops[i], time)
  }
  mutating func end() { held = nil }

  // A 24 x 16 tile list keeps the shading cost local at 100 droplets.
  static func tiles(_ drops: [SIMD4<Float>], _ size: SIMD2<Float>) -> [UInt8] {
    var result = [UInt8](repeating: 0, count: 24 * 16 * 101)
    let scale = SIMD2<Float>(24, 16) / size
    for (i, d) in drops.enumerated() {
      let margin = d.z * 1.85 + 12
      let a = simd_clamp((d.xy - margin) * scale, .zero, SIMD2(23, 15))
      let b = simd_clamp((d.xy + margin) * scale, .zero, SIMD2(23, 15))
      for y in Int(a.y)...Int(b.y) {
        for x in Int(a.x)...Int(b.x) {
          let offset = (24 * y + x) * 101
          result[offset] += 1
          result[offset + Int(result[offset])] = UInt8(i)
        }
      }
    }
    return result
  }
}

extension SIMD4 where Scalar == Float {
  var xy: SIMD2<Float> { SIMD2(x, y) }
}
