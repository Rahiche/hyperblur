import Foundation

/// One row per submission. The two asynchronous callbacks write their
/// independent measurements to the same object on the main queue.
final class Sample {
  let frame, block, levels, panel, width, height: Int
  let apple: Bool
  let elapsed, target: Double
  var presented: Double?
  var gpu: Double?

  init(
    frame: Int, block: Int, levels: Int, panel: Int, size: CGSize, apple: Bool,
    elapsed: Double, target: Double
  ) {
    self.frame = frame
    self.block = block
    self.levels = levels
    self.panel = panel
    width = Int(size.width)
    height = Int(size.height)
    self.apple = apple
    self.elapsed = elapsed
    self.target = target
  }

  var csv: String {
    [
      String(block), String(levels), apple ? "MPS" : "HyperBlur", "24",
      String(min(120, panel)), String(panel), String(Track.width), String(Track.height),
      String(width), String(height), String(frame), String(elapsed), String(target),
      presented.map { String($0) } ?? "", gpu.map { String($0) } ?? "",
    ].joined(separator: ",")
  }
}

struct Stats {
  var intervals = 0
  var duration = 0.0
  var missed = 0
  var times = [Double]()

  mutating func append(_ rows: [Sample]) {
    let stamps = rows.compactMap(\.presented).filter { $0 > 0 }.sorted()
    let hz = Double(min(120, rows.first?.panel ?? 0))
    let oldCount = intervals
    let oldDuration = duration
    for (a, b) in zip(stamps, stamps.dropFirst()) where b > a {
      duration += b - a
      intervals += 1
    }
    // On ProMotion two 12.5 ms intervals total three 120 Hz periods.
    // Rounding each gap separately would count twice the actual deficit.
    let expected = Int(((duration - oldDuration) * hz).rounded())
    missed += max(0, expected - (intervals - oldCount))
    times += rows.compactMap(\.gpu)
    times.sort()
  }

  var fps: String {
    duration > 0.15 ? String(format: "%.1f", Double(intervals) / duration) : "–"
  }
  var misses: String { duration > 0.15 ? String(missed) : "–" }
  func percentile(_ p: Double) -> String {
    if times.isEmpty { return "–" }
    let i = Double(times.count - 1) * p
    let v = times[Int(floor(i))] + (times[Int(ceil(i))] - times[Int(floor(i))]) * (i - floor(i))
    return String(format: "%.2f", v)
  }
}

final class Trial {
  struct Phase {
    var levels: Int
    var apple: Bool
  }
  let phases: [Phase]
  let file: URL?
  let warmup, seconds: Double
  private var origin: Double?
  private(set) var index = -1
  private(set) var elapsed = 0.0
  var rows = [Sample]()

  init(levels: [Int], file: URL? = nil, warmup: Double = 0.65, seconds: Double = 1.9) {
    self.file = file
    self.seconds = seconds
    self.warmup = warmup
    var schedule = [Phase]()
    for (i, level) in levels.enumerated() {
      let first = i % 2 != 0
      for apple in [first, !first, !first, first] {
        schedule.append(Phase(levels: level, apple: apple))
      }
    }
    phases = schedule
    rows.reserveCapacity(10000)
  }

  func advance(_ now: Double) -> Phase? {
    if origin == nil { origin = now + (file == nil ? 0 : 3) }
    let age = now - origin!
    let next = max(0, Int(floor(age / (seconds + warmup))))
    elapsed = age - Double(next) * (seconds + warmup) - warmup
    guard next != index else { return nil }
    index = next
    return next < phases.count ? phases[next] : nil
  }

  var draining: Bool { index >= phases.count }
  var finished: Bool { draining && elapsed + warmup > 0.5 }
  var status: String {
    if draining { return "Finishing…" }
    let state = elapsed < 0 ? "Warming up" : "Measuring"
    return "\(state)  ·  \(index + 1) of \(phases.count)"
  }
  func results() -> [Stats] {
    var summary = [Stats(), Stats()]
    for (i, phase) in phases.enumerated() {
      summary[phase.apple ? 1 : 0].append(rows.filter { $0.block == i })
    }
    return summary
  }
  func write(to url: URL) throws {
    var text =
      "segment,levels,filter,bubbles,requested_fps,display_max_hz,source_width,source_height,width,height,frame,elapsed_s,animation_clock_s,presented_s,gpu_ms\n"
    for row in rows { text += row.csv + "\n" }
    try Data(text.utf8).write(to: url, options: .withoutOverwriting)
  }
}
