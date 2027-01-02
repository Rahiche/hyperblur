import Foundation

enum Method: String, CaseIterable {
  case stock = "HyperBlur"
  case apple = "MPS"
  case grid = "HyperBlur grids"
  case reduced = "Reduced MPS"
  case pyramid = "MPS pyramid"
  case core = "Core Image"
}

struct Format: Equatable {
  let width, n: Int
  var height: Int { width * 9 / 16 }
  var sigmas: [Float] {
    (0..<n).map { 12 * powf(5, Float($0) / Float(n - 1)) }
  }
  var name: String { "\(height)p · \(n) wide levels" }
}

struct Segment {
  let format: Format
  let method: Method
}

struct Trial {
  let schedule: [Segment]
  let warm, duration: Double
  var start: Double?
  var current = -1
  var rows = [Row]()

  init(confirm: Bool) {
    var seq = [Segment]()
    if !confirm {
      // Alternate ABBA and BAAB order between formats.
      for (i, pair) in [
        (2560, 6), (3840, 3), (1920, 6), (3200, 4), (2560, 7), (3840, 4), (2560, 5),
      ].enumerated() {
        let f = Format(width: pair.0, n: pair.1)
        let m: [Method] =
          i % 2 == 0 ? [.stock, .apple, .apple, .stock] : [.apple, .stock, .stock, .apple]
        for method in m { seq.append(Segment(format: f, method: method)) }
        if i < 3 || i == 5 {
          for method in [Method.grid, .reduced, .reduced, .grid] {
            seq.append(Segment(format: f, method: method))
          }
        }
      }
      for w in [1920, 2560, 3840] {
        seq.append(Segment(format: Format(width: w, n: 6), method: .core))
      }
      warm = 0.55
      duration = 1.6
    } else {
      let f = Format(width: 3840, n: 3)
      let detail = Format(width: 3840, n: 6)
      let lead: [Method] = [.stock, .apple, .apple, .stock, .grid, .pyramid, .reduced, .core]
      let high: [Method] = [.pyramid, .grid, .reduced, .reduced, .grid, .pyramid]
      for method in lead { seq.append(Segment(format: f, method: method)) }
      for method in high { seq.append(Segment(format: detail, method: method)) }
      for method in [Method.core, .reduced, .pyramid, .grid, .apple, .stock, .stock, .apple] {
        seq.append(Segment(format: f, method: method))
      }
      warm = 0.8
      duration = 3.5
    }
    schedule = seq
    rows.reserveCapacity(16000)
  }
}
