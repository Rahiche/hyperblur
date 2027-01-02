import Foundation

@main struct Check {
  static func main() {
    let meter = Meter()
    meter.start()
    let epoch = meter.epoch
    var appleFirst = 0
    for i in 0..<66 {
      precondition(meter.wantsFrame)
      let a = meter.next(.hyper)
      precondition(!meter.wantsFrame)
      let b = meter.next(.hyper)
      if a.0 == .mps { appleFirst += 1 }
      precondition(a.0 != b.0 && a.1 == i && b.1 == i)
      for method in [a, b] {
        let value: Double = i < 6 ? 100 : method.0 == .mps ? 2 : 1
        meter.add(Reading(epoch: epoch, mode: method.0, pair: i, ms: value))
      }
    }
    precondition(meter.result?.apple == 2 && meter.result?.hyper == 1 && appleFirst == 33)
    meter.reset()
    meter.add(Reading(epoch: epoch, mode: .mps, pair: 7, ms: 98))
    precondition(meter.result == nil && meter.liveTime(.mps) == nil)
    for k in 0...120 { meter.renderCompleted(Double(k) / 60) }
    precondition(meter.fps == 60)
    var cadence = Cadence()
    for k in 0...120 {
      cadence.present(100 + Double(k) / 120)
    }
    precondition(cadence.fps == 120 && abs(cadence.p95! - 1000 / 120) < 0.001)
    cadence.present(0)
    cadence.present(Double.nan)
    cadence.present(100)
    precondition(cadence.drops == 2 && cadence.fps == 120)
    for k in 0...60 {
      cadence.present(104 + Double(k) / 60)
    }
    precondition(cadence.fps == 60 && cadence.history.count == 56)
    precondition(abs(cadence.p95! - 1000 / 60) < 0.001)
    let snapshot = MeterSnapshot(meter)
    meter.start()
    precondition(!snapshot.testing && snapshot.fps == 60 && meter.testing)
    var field = Field()
    let extent = SIMD2<Float>(1600, 900)
    let pt = SIMD2<Float>(0.99, 0.015)
    field.begin(pt, time: 1, size: extent)
    precondition(field.drops.count == 25)
    field.drag(SIMD2<Float>(0.52, 0.53), time: 1.3)
    let d = field.layout(1.3, extent).last!
    precondition(abs(d.x - 832) < 1 && abs(d.y - 477) < 1)
    field.end()
    field.reset(100)
    for i in 0...240 {
      let drops = field.layout(Double(i) * 0.08, extent)
      let bins = Field.tiles(drops, extent)
      precondition(drops.count == 100)
      for tile in 0..<(16 * 24) {
        let n = Int(bins[tile * 101])
        precondition(n < 101)
        let ids = bins[tile * 101 + 1..<tile * 101 + 1 + n]
        precondition(Set(ids).count == n)
      }
    }
    print("60 balanced pairs • reset • render rate • add • drag • 100 drops in 241 layouts passed")
  }
}
