import CoreVideo
import FlutterMacOS
import Metal

// Flutter samples a small shared BGRA texture. Never recycle a pixel
// buffer while the engine still owns a reference.
final class TileOutput: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var latest: CVPixelBuffer?
  private var submitted = 0
  private var fetched = 0
  private var lastFetched = 0
  private var cache: CVMetalTextureCache?
  private var pool: CVPixelBufferPool?
  let width: Int, height: Int
  init(_ lab: AppleTiles) throws {
    width = lab.knots.width
    height = lab.knots.height
    super.init()
    let attrs =
      [
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
        kCVPixelBufferMetalCompatibilityKey: true,
        kCVPixelBufferIOSurfacePropertiesKey: [:],
      ] as CFDictionary
    guard CVMetalTextureCacheCreate(nil, nil, lab.gpu, nil, &cache) == kCVReturnSuccess,
      CVPixelBufferPoolCreate(nil, nil, attrs, &pool) == kCVReturnSuccess
    else { throw TileError.allocation }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    if lastFetched != submitted {
      fetched += 1
      lastFetched = submitted
    }
    return latest.map { Unmanaged.passRetained($0) }
  }
  func counts() -> [Int] {
    lock.lock()
    defer { lock.unlock() }
    return [submitted, fetched]
  }

  func render(_ lab: AppleTiles, _ method: String, _ shift: SIMD2<UInt32>) throws -> Double {
    var raw: CVPixelBuffer?
    var backing: CVMetalTexture?
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool!, &raw) == kCVReturnSuccess,
      let buffer = raw,
      CVMetalTextureCacheCreateTextureFromImage(
        nil, cache!, buffer, nil, .bgra8Unorm, width, height, 0, &backing) == kCVReturnSuccess,
      let cv = backing, let texture = CVMetalTextureGetTexture(cv)
    else { throw TileError.allocation }
    let duration = try withExtendedLifetime(cv) {
      try lab.draw(method, shift, full: false, external: texture)
    }
    lock.lock()
    latest = buffer
    submitted += 1
    lock.unlock()
    return duration
  }
}
