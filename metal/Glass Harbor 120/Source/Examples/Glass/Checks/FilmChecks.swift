import AVFoundation
import Foundation

/// Run from Examples/Glass on a Mac, alongside the measurement checks.
@main
struct FilmChecks {
  static func main() async throws {
    precondition(Film.sintel.next == .cosmos && Film.cosmos.next == .sintel)
    for size in [
      CGSize(width: 375, height: 647), CGSize(width: 667, height: 375),
      CGSize(width: 740, height: 425), CGSize(width: 1152, height: 648),
    ] {
      let ui = Instruments(size: size)
      let point = CGPoint(x: size.width * 0.48, y: size.width < 640 ? 156 : 42)
      precondition(ui.hit(point) == .film)
      // Target chips and playback speed work in both compact layouts.
      let row = size.height - (size.width < 640 ? 91 : 42)
      let targets = stride(from: 0.0, to: Double(size.width), by: 2).compactMap {
        ui.hit(CGPoint(x: $0, y: row))
      }
      for button in [Control.hz30, .hz60, .hz120, .speed] {
        precondition(targets.contains(button))
      }
      precondition(ui.hit(CGPoint(x: 40, y: 42)) == .apple)
      precondition(
        ui.hit(CGPoint(x: size.width - 65, y: size.height - (size.width < 640 ? 91 : 42)))
          == .compare)
    }

    for (film, w, h, count) in [(Film.sintel, 4096, 1744, 400), (.cosmos, 2048, 858, 384)] {
      let url = URL(fileURLWithPath: "Media/\(film.rawValue).mp4")
      let asset = AVURLAsset(url: url)
      let tracks = try await asset.load(.tracks)
      precondition(tracks.count == 1 && tracks[0].mediaType == .video)
      let rate = try await tracks[0].load(.nominalFrameRate)
      precondition(abs(rate - 24) < 0.001)
      try await verifyLoop(url, w, h, count)
      print("\(film.title) • \(w)×\(h) • 24 fps • \(count) frames • silent • loop verified")
    }
  }

  private static func verifyLoop(_ url: URL, _ w: Int, _ h: Int, _ count: Int) async throws {
    let movie = Movie(url)
    defer { movie.stop() }
    let deadline = ProcessInfo.processInfo.systemUptime + 90
    for i in 0...count {
      let clock = Double(i) / 24
      while true {
        precondition(movie.error == nil && ProcessInfo.processInfo.systemUptime < deadline)
        guard let frame = movie.take(at: clock) else {
          try await Task.sleep(nanoseconds: 1_000_000)
          continue
        }
        precondition(frame.loop == i / count && abs(frame.time - clock) < 0.001)
        precondition(
          CVPixelBufferGetWidth(frame.pixel) == w && CVPixelBufferGetHeight(frame.pixel) == h)
        precondition(CVPixelBufferGetPixelFormatType(frame.pixel) == kCVPixelFormatType_32BGRA)
        break
      }
    }
  }
}
