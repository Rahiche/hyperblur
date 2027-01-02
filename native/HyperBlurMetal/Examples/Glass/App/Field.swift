import Foundation

enum Method: String, CaseIterable {
  case fused = "HyperBlur"
  case split = "Split"
  case box = "Box"
  case dense = "Dense"
  case pyramid = "MPS pyramid"
  case full = "Full MPS"
}

struct Format: Equatable {
  let width, n: Int
  var height: Int { width * 9 / 16 }
  var sigmas: [Float] {
    (0..<n).map { 12 * powf(5, Float($0) / Float(n - 1)) }
  }
  var name: String { "\(height)p · \(n) wide levels" }
}
