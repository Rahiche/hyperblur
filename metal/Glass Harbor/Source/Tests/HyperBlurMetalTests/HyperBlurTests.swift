import HyperBlurMetal
import Metal
import XCTest

final class HyperBlurTests: XCTestCase {
  private var device: MTLDevice!
  private var queue: MTLCommandQueue!
  private var blur: HyperBlur!

  override func setUpWithError() throws {
    device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    queue = try XCTUnwrap(device.makeCommandQueue())
    blur = try HyperBlur(device: device)
  }

  private func texture(
    _ w: Int, _ h: Int, _ usage: MTLTextureUsage,
    _ format: MTLPixelFormat = .bgra8Unorm
  ) throws -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: format, width: w, height: h, mipmapped: false)
    d.storageMode = .shared
    d.usage = usage
    return try XCTUnwrap(device.makeTexture(descriptor: d))
  }

  // Readback is confined to tests. Fill pixels in BGRA byte order.
  private func render(
    _ plan: HyperBlur.Plan, _ w: Int, _ h: Int,
    _ pattern: (Int, Int) -> SIMD4<UInt8>
  ) throws -> [SIMD4<UInt8>] {
    let input = try texture(w, h, .shaderRead)
    let output = try texture(w, h, .shaderWrite)
    let region = MTLRegionMake2D(0, 0, w, h)
    var pixels = (0..<(w * h)).map { pattern($0 % w, $0 / w) }
    pixels.withUnsafeBytes {
      input.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 4 * w)
    }
    let command = try XCTUnwrap(queue.makeCommandBuffer())
    try plan.encode(command, from: input, to: output)
    XCTAssertEqual(command.status, .notEnqueued)
    command.commit()
    command.waitUntilCompleted()
    if let error = command.error { throw error }
    XCTAssertEqual(command.status, .completed)
    pixels.withUnsafeMutableBytes {
      output.getBytes($0.baseAddress!, bytesPerRow: 4 * w, from: region, mipmapLevel: 0)
    }
    return pixels
  }

  func testPremultipliedColorAtEveryBorderAndExtremeStrength() throws {
    let color = SIMD4<UInt8>(13, 54, 103, 127)
    for (w, h) in [(1, 1), (5, 3), (137, 71)] {
      for strength: Float in [12, 80] {
        let plan = try blur.plan(width: w, height: h, strength: strength)
        let result = try render(plan, w, h) { _, _ in color }
        for channel in 0..<4 {
          let worst = result.map { abs(Int($0[channel]) - Int(color[channel])) }.max()
          XCTAssertLessThanOrEqual(try XCTUnwrap(worst), 1)
        }
      }
    }
  }

  func testStrengthAndMovingStepOnReusedPlan() throws {
    let w = 1025
    let h = 37
    for strength: Float in [12, 16, 23.9, 24, 32, 64, 80] {
      let plan = try blur.plan(width: w, height: h, strength: strength)
      for edge in [496, 519] {
        let image = try render(plan, w, h) { x, _ in
          let c: UInt8 = x >= edge ? 255 : 0
          return SIMD4(c, c, c, 255)
        }
        let row = (0..<w).map { Double(image[(h / 2) * w + $0].x) }
        XCTAssertTrue(zip(row, row.dropFirst()).allSatisfy { $0 <= $1 })
        func crossing(_ value: Double) throws -> Double {
          let i = try XCTUnwrap(row.firstIndex { $0 >= value })
          guard i > 0 else { return 0 }
          return Double(i) - 0.5 + (value - row[i - 1]) / (row[i] - row[i - 1])
        }
        let width = try crossing(229.5) - crossing(25.5)
        XCTAssertEqual(width / (Double(strength) * 2.563103), 1, accuracy: 0.045)
        XCTAssertEqual(try crossing(127.5), Double(edge), accuracy: 1.2)
      }
    }
  }

  func testBrightEdgeClampsOriginalPixels() throws {
    let w = 521
    let h = 9
    let plan = try blur.plan(width: w, height: h, strength: 32)
    let row = try render(plan, w, h) { x, _ in
      SIMD4(x == 0 ? 255 : 0, 0, x == w - 1 ? 255 : 0, 255)
    }
    XCTAssertEqual(Int(row[0].x), 128, accuracy: 8)
    XCTAssertEqual(Int(row[w - 1].z), 128, accuracy: 8)
    XCTAssertEqual(row[w / 2], SIMD4(0, 0, 0, 255))
  }

  func testMovingFineStripesStayUniform() throws {
    let w = 513
    let h = 29
    let plan = try blur.plan(width: w, height: h, strength: 16)
    var codes: [Int] = []
    for phase in 0..<7 {
      let image = try render(plan, w, h) { x, _ in
        SIMD4((x + phase) % 7 < 3 ? 255 : 0, 0, 0, 255)
      }
      codes += (128..<(w - 128)).map { Int(image[(h / 2) * w + $0].x) }
    }
    XCTAssertGreaterThanOrEqual(try XCTUnwrap(codes.min()), 108)
    XCTAssertLessThanOrEqual(try XCTUnwrap(codes.max()), 111)
    XCTAssertLessThanOrEqual(try XCTUnwrap(codes.max()) - XCTUnwrap(codes.min()), 2)
  }

  func testInvalidParametersAndTexturesFailBeforeDispatch() throws {
    for strength: Float in [11.99, 80.1, .nan, .infinity] {
      XCTAssertThrowsError(try blur.plan(width: 16, height: 16, strength: strength)) {
        guard case HyperBlurError.invalidStrength = $0 else { return XCTFail("\($0)") }
      }
    }
    for size in [-1, 0, 16385] {
      XCTAssertThrowsError(try blur.plan(width: size, height: 16, strength: 32)) {
        guard case HyperBlurError.invalidSize = $0 else { return XCTFail("\($0)") }
      }
    }
    let plan = try blur.plan(width: 16, height: 16, strength: 32)
    let input = try texture(16, 16, [.shaderRead, .shaderWrite])
    let cmd = try XCTUnwrap(queue.makeCommandBuffer())
    let rejected = [
      input, try texture(17, 16, .shaderWrite), try texture(16, 16, .shaderRead),
      try texture(16, 16, .shaderWrite, .rgba8Unorm),
    ]
    for dst in rejected {
      XCTAssertThrowsError(try plan.encode(cmd, from: input, to: dst)) {
        guard case HyperBlurError.incompatibleTexture = $0 else { return XCTFail("\($0)") }
      }
    }
  }
}
