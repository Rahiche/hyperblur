@preconcurrency import AVFoundation

/// Titles and rights information for the two silent excerpts. See FilmCredits.md
/// in the app bundle for the original renders, edit list and CC BY terms.
enum Film: String, CaseIterable {
  case sintel = "Sintel"
  case cosmos = "Cosmos"
  var title: String { self == .sintel ? "Sintel" : "Cosmos Laundromat" }
  var next: Film { self == .sintel ? .cosmos : .sintel }
  var url: URL { Bundle.main.url(forResource: rawValue, withExtension: "mp4")! }
  var credit: String {
    self == .sintel ? "© Blender Foundation  ·  CC BY 3.0" : "(CC) Blender Foundation  ·  CC BY 3.0"
  }
  static func source(_ url: URL) -> Film? { allCases.first { $0.url == url } }
}

/// A bounded queue of decoded, timestamped frames. Decode ahead across loop
/// boundaries. The display clock never waits for file IO or conversion.
/// Queue state is condition-protected. Only the render thread uses origin.
/// The AVAssetReader and track stay on the decode worker after setup.
final class Movie: @unchecked Sendable {
  struct Frame {
    let pixel: CVPixelBuffer
    let time: Double
    let turn: SIMD4<Float>
    let loop: Int
  }
  private let url: URL
  private let lock = NSCondition()
  private var frames = [Frame]()
  private var stopped = false
  private var failure: String?
  private var origin: Double?

  init(_ url: URL) {
    self.url = url
    Task { await prepare() }
  }

  func stop() {
    lock.lock()
    stopped = true
    lock.broadcast()
    lock.unlock()
  }

  var error: String? {
    lock.lock()
    defer { lock.unlock() }
    return failure
  }

  // Called only by the renderer. Reset the playback clock after a pause or
  // stall so a slow display cannot build up a backlog of stale frames.
  func take(at now: Double) -> Frame? {
    lock.lock()
    defer { lock.unlock() }
    guard let first = frames.first else { return nil }
    if origin == nil || now - origin! - first.time > 0.18 {
      origin = now - first.time
    }
    let target = now - origin! + 0.002
    var result: Frame?
    while let item = frames.first, item.time <= target {
      result = frames.removeFirst()
    }
    if result != nil { lock.signal() }
    return result
  }

  private func prepare() async {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    let asset = AVURLAsset(url: url)
    do {
      guard let track = try await asset.loadTracks(withMediaType: .video).first else {
        fail()
        return
      }
      let m = try await track.load(.preferredTransform)
      let fps = try await track.load(.nominalFrameRate)
      let rotation = SIMD4(Float(m.a), Float(m.b), Float(m.c), Float(m.d))
      let fallback = 1.0 / Double(max(1, fps))
      await withCheckedContinuation { resume in
        DispatchQueue(label: "Glass.decode", qos: .userInitiated).async {
          self.decode(asset, track, rotation, fallback)
          resume.resume()
        }
      }
    } catch { fail() }
  }

  private func decode(
    _ asset: AVURLAsset, _ track: AVAssetTrack, _ rotation: SIMD4<Float>, _ fallback: Double
  ) {
    var start = 0.0
    var loop = 0
    do {
      while true {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
          track: track,
          outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
          ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
          fail()
          return
        }
        reader.add(output)
        guard reader.startReading() else {
          fail()
          return
        }
        var firstTime: Double?
        var end = start
        while true {
          lock.lock()
          while !stopped && frames.count >= 3 { lock.wait() }
          let done = stopped
          lock.unlock()
          if done {
            reader.cancelReading()
            return
          }
          let frame: Frame? = autoreleasepool {
            guard let sample = output.copyNextSampleBuffer(),
              let buffer = CMSampleBufferGetImageBuffer(sample)
            else { return nil }
            let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if firstTime == nil { firstTime = t }
            let pts = start + max(0, t - firstTime!)
            let duration = CMSampleBufferGetDuration(sample).seconds
            end = pts + (duration.isFinite && duration > 0 ? duration : fallback)
            return Frame(pixel: buffer, time: pts, turn: rotation, loop: loop)
          }
          guard let frame else { break }
          lock.lock()
          frames.append(frame)
          lock.unlock()
        }
        guard reader.status == .completed, firstTime != nil else {
          fail()
          return
        }
        start = end
        loop += 1
      }
    } catch { fail() }
  }

  private func fail() {
    lock.lock()
    failure = "Couldn’t decode movie"
    lock.unlock()
  }
}
