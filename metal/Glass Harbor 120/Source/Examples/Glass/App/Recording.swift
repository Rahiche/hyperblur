#if os(macOS) || HARBOR_GAME_LOOP
  #if os(macOS)
    import AppKit
  #else
    import UIKit
  #endif
  import AVFoundation
  import Metal

  /// A local recording mode for the README. Capture the composited drawable,
  /// including the live HUD, after the measured blur command has completed.
  final class Recording {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let queue = DispatchQueue(label: "Glass.record")
    private var ending = false
    private var origin: Double?
    private var next = 0.0
    private var written = 0
    private var skipped = 0
    static let size = CGSize(width: 1600, height: 900)

    #if HARBOR_GAME_LOOP && os(iOS)
      var results: URL?
    #endif
    private var rows = "film,width,height,strength,pair,warmup,method,gpu_ms\n"

    func log(_ film: Film, source: MTLTexture, strength: Int, pair: Int, mode: Mode, ms: Double) {
      rows += "\(film.title),\(source.width),\(source.height),\(strength),"
      rows += "\(pair),\(pair < Meter.warmup),\(mode.title),\(ms)\n"
    }

    init(url: URL) throws {
      writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
      input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
          AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1600, AVVideoHeightKey: 900,
          AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: 20_000_000, AVVideoExpectedSourceFrameRateKey: 60,
            AVVideoMaxKeyFrameIntervalKey: 60, AVVideoAllowFrameReorderingKey: false,
          ],
        ])
      input.expectsMediaDataInRealTime = true
      adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: 1600, kCVPixelBufferHeightKey as String: 900,
          kCVPixelBufferMetalCompatibilityKey as String: true,
          kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
      writer.add(input)
      guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
      writer.startSession(atSourceTime: .zero)
    }

    func elapsed(_ now: Double) -> Double {
      if origin == nil { origin = now }
      return now - origin!
    }

    func copy(
      _ texture: MTLTexture, into cmd: MTLCommandBuffer, time: Double,
      cache: CVMetalTextureCache
    ) {
      guard !ending, time >= next, let pool = adaptor.pixelBufferPool else { return }
      next = time + 0.009
      var raw: CVPixelBuffer?
      var wrapped: CVMetalTexture?
      guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &raw) == kCVReturnSuccess,
        let raw,
        CVMetalTextureCacheCreateTextureFromImage(
          nil, cache, raw, nil, .bgra8Unorm, 1600, 900, 0, &wrapped) == kCVReturnSuccess,
        let wrapped, let dst = CVMetalTextureGetTexture(wrapped),
        texture.width == dst.width, texture.height == dst.height,
        let blit = cmd.makeBlitCommandEncoder()
      else { return }
      blit.copy(from: texture, to: dst)
      blit.endEncoding()
      cmd.addCompletedHandler { [self] completed in
        withExtendedLifetime(wrapped) {}
        queue.async { [self] in
          guard completed.status == .completed, input.isReadyForMoreMediaData else {
            skipped += 1
            return
          }
          if adaptor.append(
            raw, withPresentationTime: CMTime(seconds: time, preferredTimescale: 60000))
          {
            written += 1
          } else {
            skipped += 1
          }
        }
      }
    }

    func finish(after command: MTLCommandBuffer) {
      guard !ending else { return }
      ending = true
      let samples = Data(rows.utf8)
      command.addCompletedHandler { [self] _ in
        queue.async { [self] in
          input.markAsFinished()
          writer.finishWriting { [self] in
            print(
              "Capture ended: \(written) written, \(skipped) skipped. Status \(writer.status.rawValue)"
            )
            #if os(macOS)
              let csv = writer.outputURL.deletingPathExtension().appendingPathExtension("csv")
              try? samples.write(to: csv, options: .withoutOverwriting)
              DispatchQueue.main.async { NSApp.terminate(nil) }
            #else
              if let results {
                try? samples.write(
                  to: results.appendingPathComponent("timings.csv"), options: .atomic)
                let movie = results.appendingPathComponent("Harbor.mp4")
                var details =
                  "written \(written), skipped \(skipped), status \(writer.status.rawValue)"
                if writer.status == .completed {
                  do { try FileManager.default.moveItem(at: writer.outputURL, to: movie) } catch {
                    details += ", move failed"
                  }
                }
                try? details.write(
                  to: results.appendingPathComponent("capture.txt"), atomically: true,
                  encoding: .utf8)
              }
              DispatchQueue.main.async {
                UIApplication.shared.open(URL(string: "firebase-game-loop-complete://")!)
              }
            #endif
          }
        }
      }
    }
  }
#endif
