import Combine
import Foundation

final class Readout: ObservableObject {
  @Published var method = Method.fused
  @Published var format = Format(width: 3840, n: 3)
  @Published var status = "Starting…"
  @Published var auto = true
  @Published var iris = false
  @Published var scene: Float = 0
  @Published var paused = false
}
