import Foundation
import HyperBlurMetal
import MetalPerformanceShaders
import XCTest

/// Opt in with HYPERBLUR_BENCHMARK=1. No speed threshold or display work.
final class DeviceComparisonTests: XCTestCase {
  func testMPSComparison() throws {
    #if targetEnvironment(simulator)
      throw XCTSkip("Use physical hardware for GPU timings.")
    #else
      try XCTSkipUnless(
        ProcessInfo.processInfo.environment["HYPERBLUR_BENCHMARK"] == "1",
        "Opt-in hardware measurement. See README.")
      let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
      let queue = try XCTUnwrap(device.makeCommandQueue())
      let blur = try HyperBlur(device: device)
      for width in [1920, 3840] {
        try autoreleasepool {
          try measureGPU(queue, blur, width: width, height: width * 9 / 16, strength: 32)
        }
      }
    #endif
  }

  private func measureGPU(
    _ queue: MTLCommandQueue, _ blur: HyperBlur, width: Int,
    height: Int, strength: Float
  ) throws {
    let device = queue.device
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    descriptor.storageMode = .private
    descriptor.usage = [.shaderRead, .shaderWrite]
    func texture() throws -> MTLTexture {
      try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }
    let inputs = [try texture(), try texture()]
    let output = try texture()
    let plan = try blur.plan(width: width, height: height, strength: strength)
    let mps = MPSImageGaussianBlur(device: device, sigma: strength)
    mps.edgeMode = .clamp

    func complete(_ command: MTLCommandBuffer) throws {
      command.commit()
      command.waitUntilCompleted()
      if let error = command.error { throw error }
      XCTAssertEqual(command.status, .completed)
    }

    // Initialize two full-size private textures before timing. Use the same
    // inputs, destination and command queue for both methods in every pair.
    let staging = try XCTUnwrap(
      device.makeBuffer(length: width * height * 4, options: .storageModeShared))
    let pixels = staging.contents().bindMemory(to: UInt32.self, capacity: width * height)
    for (i, input) in inputs.enumerated() {
      for k in 0..<(width * height) {
        let color = UInt32(k + 173 * i) &* 2_654_435_761
        pixels[k] = 0xff00_0000 | (color >> 8)
      }
      let command = try XCTUnwrap(queue.makeCommandBuffer())
      let copy = try XCTUnwrap(command.makeBlitCommandEncoder())
      copy.copy(
        from: staging, sourceOffset: 0, sourceBytesPerRow: width * 4,
        sourceBytesPerImage: width * height * 4,
        sourceSize: MTLSize(width: width, height: height, depth: 1), to: input, destinationSlice: 0,
        destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
      copy.endEncoding()
      try complete(command)
    }

    var samples = [[Double](), [Double]()]
    for i in 0..<132 {
      let input = inputs[i % 2]
      for method in (i % 4 < 2 ? [0, 1] : [1, 0]) {
        try autoreleasepool {
          let buffer = try XCTUnwrap(queue.makeCommandBuffer())
          if method == 0 {
            try plan.encode(buffer, from: input, to: output)
          } else {
            mps.encode(commandBuffer: buffer, sourceTexture: input, destinationTexture: output)
          }
          try complete(buffer)
          let ms = (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
          guard ms.isFinite, ms > 0 else { throw XCTSkip("GPU timestamps unavailable.") }
          if i >= 12 { samples[method].append(ms) }
        }
      }
    }
    for (name, values) in zip(["HyperBlur", "MPS"], samples) {
      let ordered = values.sorted()
      let median = (ordered[59] + ordered[60]) / 2
      let p95 = ordered[113]
      print(
        "\(device.name) \(width)x\(height) strength \(strength) \(name): "
          + String(format: "median %.4f ms, p95 %.4f ms", median, p95))
    }
  }
}
