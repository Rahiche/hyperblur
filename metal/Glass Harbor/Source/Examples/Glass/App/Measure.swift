import Foundation
import Metal

enum Mode: Int {
  case mps, hyper
  var title: String { self == .hyper ? "HyperBlur" : "Apple MPS" }
}

struct Reading {
  let epoch: Int
  let mode: Mode
  let pair: Int?
  let ms: Double
}

extension Array where Element == Double {
  var median: Double? {
    if isEmpty { return nil }
    let v = sorted()
    return (v[(v.count - 1) / 2] + v[v.count / 2]) * 0.5
  }
}

/// Updated on the main thread from completed GPU buffers, never CPU encode times.
final class Meter {
  static let warmup = 6, samples = 60
  private(set) var epoch = 0
  private var live = [[Double](), [Double]()]
  private var pairs = [[Double](), [Double]()]
  private var composites = [Double]()
  private(set) var testing = false
  private(set) var submitted = 0
  private var completed = 0
  private(set) var result: (apple: Double, hyper: Double)?
  private var startedAt = 0.0
  var timedOut: Bool { testing && ProcessInfo.processInfo.systemUptime - startedAt > 18 }
  var progress: Double { min(1, Double(completed) / Double((Self.samples + Self.warmup) * 2)) }
  var fps: Int? {
    guard composites.count >= 5, let first = composites.first, let last = composites.last,
      last > first
    else { return nil }
    return Int((Double(composites.count - 1) / (last - first)).rounded())
  }

  func renderCompleted(_ seconds: Double) {
    guard seconds > 0 && seconds.isFinite, seconds > (composites.last ?? 0) else { return }
    composites.append(seconds)
    while composites.count > 2, seconds - composites[0] > 1 { composites.removeFirst() }
  }

  func reset(keepResult: Bool = false) {
    epoch += 1
    live = [[], []]
    pairs = [[], []]
    testing = false
    submitted = 0
    completed = 0
    if !keepResult { result = nil }
  }

  func start() {
    reset()
    testing = true
    startedAt = ProcessInfo.processInfo.systemUptime
  }

  // Alternate which filter goes first. Each pair uses one held source
  // texture for two successive display draws, then advances the video.
  var wantsFrame: Bool { !testing || submitted.isMultiple(of: 2) }
  var awaitingResults: Bool { testing && submitted >= (Self.samples + Self.warmup) * 2 }
  func next(_ mode: Mode) -> (Mode, Int?) {
    guard testing else { return (mode, nil) }
    let i = submitted / 2
    let nextMode: Mode = ((submitted + i) % 2 == 0) ? .mps : .hyper
    submitted += 1
    return (nextMode, i)
  }

  func liveTime(_ mode: Mode) -> Double? { live[mode.rawValue].median }

  @discardableResult
  func add(_ r: Reading) -> Bool {
    guard r.epoch == epoch, r.ms > 0, r.ms.isFinite else { return false }
    let index = r.mode.rawValue
    live[index].append(r.ms)
    if live[index].count > 30 { live[index].removeFirst() }
    guard testing, let pair = r.pair else { return false }
    if pair >= Self.warmup { pairs[index].append(r.ms) }
    completed += 1
    if pairs[0].count == Self.samples && pairs[1].count == Self.samples {
      result = (pairs[0].median!, pairs[1].median!)
      testing = false
      return true
    }
    return false
  }
}
