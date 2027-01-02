@_spi(Benchmark) import HyperBlurMetal
import Metal
import XCTest

final class VariableTests: XCTestCase {
  private var device: MTLDevice!
  private var queue: MTLCommandQueue!
  private var filter: HyperBlur!
  override func setUpWithError() throws {
    device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    queue = try XCTUnwrap(device.makeCommandQueue())
    filter = try HyperBlur(device: device)
  }
  private func make(_ w: Int, _ h: Int, _ pf: MTLPixelFormat = .bgra8Unorm) throws -> MTLTexture {
    let desc = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: pf, width: w, height: h, mipmapped: false)
    desc.usage = [.shaderRead, .renderTarget]
    desc.storageMode = .shared
    return try XCTUnwrap(device.makeTexture(descriptor: desc))
  }
  private func run(
    _ plan: HyperBlur.VariablePlan, _ w: Int, _ h: Int, _ input: [UInt32],
    _ mask: HyperBlur.FocusMask,
    _ strategy: HyperBlur.VariablePlan.Strategy = .fused, scale: Int = 1
  ) throws -> [UInt32] {
    let src = try make(w, h)
    let dst = try make(w / scale, h / scale)
    input.withUnsafeBytes {
      src.replace(
        region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!,
        bytesPerRow: w * 4)
    }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = dst
    pass.colorAttachments[0].storeAction = .store
    let cmd = try XCTUnwrap(queue.makeCommandBuffer())
    if strategy == .fused {
      try plan.encode(cmd, from: src, mask: mask, into: pass)
    } else {
      try plan.process(cmd, from: src, mask: mask, into: pass, strategy: strategy)
    }
    cmd.commit()
    cmd.waitUntilCompleted()
    if let error = cmd.error { throw error }
    var out = Array(repeating: UInt32(0), count: dst.width * dst.height)
    out.withUnsafeMutableBytes {
      dst.getBytes(
        $0.baseAddress!, bytesPerRow: 4 * dst.width,
        from: MTLRegionMake2D(0, 0, dst.width, dst.height), mipmapLevel: 0)
    }
    return out
  }
  func testValidation() throws {
    for array: [Float] in [
      [], [11], [80.001], [12, 12], [80, 13], [.nan], Array(12...22).map(Float.init),
    ] {
      XCTAssertThrowsError(try filter.variablePlan(width: 10, height: 17, strengths: array))
    }
    XCTAssertThrowsError(try filter.variablePlan(width: 0, height: 13))
    let p = try filter.variablePlan(width: 5, height: 7)
    let cmd = try XCTUnwrap(queue.makeCommandBuffer())
    let src = try make(5, 7)
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = src
    XCTAssertThrowsError(
      try p.encode(cmd, from: src, mask: .band(center: 0.5, slope: 0), into: pass))
    XCTAssertThrowsError(
      try p.encode(cmd, from: src, mask: .band(center: .nan, slope: 0), into: pass))
  }
  func testTextureDestination() throws {
    let p = try filter.variablePlan(width: 5, height: 7, strengths: [24])
    let src = try make(5, 7)
    let dst = try make(3, 4)
    let pixels = Array(repeating: UInt32(0xff60_4080), count: 35)
    pixels.withUnsafeBytes {
      src.replace(
        region: MTLRegionMake2D(0, 0, 5, 7), mipmapLevel: 0, withBytes: $0.baseAddress!,
        bytesPerRow: 20)
    }
    let cmd = try XCTUnwrap(queue.makeCommandBuffer())
    XCTAssertThrowsError(try p.encode(cmd, from: src, mask: .texture(dst), to: dst))
    try p.encode(cmd, from: src, mask: .band(center: 0.5, slope: 0), to: dst)
    cmd.commit()
    cmd.waitUntilCompleted()
    XCTAssertEqual(cmd.status, .completed)
    var result = Array(repeating: UInt32(0), count: 12)
    result.withUnsafeMutableBytes {
      dst.getBytes(
        $0.baseAddress!, bytesPerRow: 12, from: MTLRegionMake2D(0, 0, 3, 4), mipmapLevel: 0)
    }
    XCTAssertTrue(result.allSatisfy { $0 == pixels[0] })
  }
  func testConstantAndOddBorders() throws {
    for (w, h) in [(1, 1), (13, 2), (69, 47), (257, 139)] {
      let p = try filter.variablePlan(width: w, height: h, strengths: [12, 23, 24, 47, 48, 80])
      let input = Array(repeating: UInt32(0x8070_3010), count: w * h)
      let out = try run(p, w, h, input, .band(center: 0.2, slope: 0.9))
      XCTAssertTrue(out == input, "Failed \(w)x\(h)")
    }
  }
  func testMaskAndDirectRendering() throws {
    let p = try filter.variablePlan(width: 128, height: 64)
    let input = (0..<(128 * 64)).map { UInt32($0 % 128 < 64 ? 0xff00_0000 : 0xffff_ffff) }
    let mask = try make(1, 1, .r8Unorm)
    var level: UInt8 = 0
    mask.replace(
      region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &level, bytesPerRow: 1)
    let sharp = try run(p, 128, 64, input, .texture(mask))
    XCTAssertTrue(sharp == input)
    level = 255
    mask.replace(
      region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &level, bytesPerRow: 1)
    let blurred = try run(p, 128, 64, input, .texture(mask))
    let band = try run(p, 128, 64, input, .band(center: -1, slope: 0))
    XCTAssertTrue(blurred == band)
    XCTAssertTrue((90...160).contains(Int(band[63] & 255)))
    XCTAssertEqual(try run(p, 128, 64, input, .texture(mask), scale: 2).count, 2048)
    XCTAssertLessThan(
      try filter.variablePlan(width: 3840, height: 2160, strengths: [12, 17, 23, 32, 44, 60])
        .scratchBytes, 3840 * 2160 * 4)
  }
  func testCullingMatchesDenseDuringMotion() throws {
    let w = 1001
    let h = 573
    let p = try filter.variablePlan(
      width: w, height: h, strengths: [12, 18, 24, 30, 40, 48, 60, 72, 80])
    for i in 0..<7 {
      let bytes = (0..<(w * h)).map {
        UInt32(truncatingIfNeeded: ($0 + i) * 2_654_435_761) | 0xff00_0000
      }
      let mask = HyperBlur.FocusMask.band(center: Float(i) / 5 - 0.1, slope: sin(Float(i)))
      for scale in [1, 2] {
        let a = try run(p, w, h, bytes, mask, scale: scale)
        let b = try run(p, w, h, bytes, mask, .dense, scale: scale)
        XCTAssertTrue(a == b, "pose \(i), scale \(scale)")
      }
    }
  }
}
