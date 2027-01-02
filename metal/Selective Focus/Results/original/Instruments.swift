import Combine
import Foundation
final class Readout: ObservableObject {
  @Published var method = Method.stock
  @Published var format = Format(width:2560,n:6)
  @Published var status = "Starting…"
  @Published var auto = true
  @Published var paused = false
}
