import Foundation

enum Method: String, CaseIterable {
  case stock = "HyperBlur"
  case apple = "MPS"
  case grid = "HyperBlur grids"
  case reduced = "Reduced MPS"
  case core = "Core Image"
}

struct Format: Equatable {
  let width, n: Int
  var height: Int { width * 9 / 16 }
  var sigmas: [Float] {
    (0..<n).map { 12 * powf(5,Float($0)/Float(n-1)) }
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
      // Each member of a pair goes first twice over adjacent formats.
      for (i, pair) in [(2560,6),(3840,3),(1920,6),(3200,4),(2560,7),(3840,4),(2560,5)].enumerated() {
        let f = Format(width:pair.0,n:pair.1)
        let m: [Method] = i%2 == 0 ? [.stock,.apple,.apple,.stock] : [.apple,.stock,.stock,.apple]
        for method in m { seq.append(Segment(format:f,method:method)) }
        if i < 3 || i == 5 {
          for method in [Method.grid,.reduced,.reduced,.grid] { seq.append(Segment(format:f,method:method)) }
        }
      }
      for w in [1920,2560,3840] { seq.append(Segment(format:Format(width:w,n:6),method:.core)) }
      warm = 0.55
      duration = 1.6
    } else {
      let f = Format(width:2560,n:6)
      for method in [Method.apple,.stock,.reduced,.grid,.core,.grid,.reduced,.stock,.apple] {
        seq.append(Segment(format:f,method:method))
      }
      warm = 1
      duration = 4
    }
    schedule = seq
    rows.reserveCapacity(16000)
  }
}
