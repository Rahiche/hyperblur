import Foundation
import HyperBlurMetal
import Metal

/// The interactive and headless paths use the same full-frame Metal passes.
struct Track {
  static let width = 1920, height = 1080

  private struct Viewport {
    var size: SIMD2<Float>
    var crop: SIMD2<Float>
    var turn: SIMD4<Float>
  }
  private let scene: MTLComputePipelineState
  private let pipeline: MTLRenderPipelineState

  init(device: MTLDevice, library: MTLLibrary) throws {
    let desc = MTLRenderPipelineDescriptor()
    desc.vertexFunction = library.makeFunction(name: "glassVertex")
    desc.fragmentFunction = library.makeFunction(name: "glassFragment")
    desc.colorAttachments[0].pixelFormat = .bgra8Unorm
    pipeline = try device.makeRenderPipelineState(descriptor: desc)
    guard let function = library.makeFunction(name: "lightRun") else {
      throw HyperBlurError.missingShader("lightRun")
    }
    scene = try device.makeComputePipelineState(function: function)
  }

  func generate(_ target: MTLTexture, on command: MTLCommandBuffer, at time: Double) throws {
    guard let e = command.makeComputeCommandEncoder() else { throw HyperBlurError.encoder }
    var seconds = Float(time)
    e.setComputePipelineState(scene)
    e.setTexture(target, index: 0)
    e.setBytes(&seconds, length: 4, index: 0)
    e.dispatchThreadgroups(
      MTLSize(width: (target.width + 15) / 16, height: (target.height + 7) / 8, depth: 1),
      threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
    e.endEncoding()
  }

  func compose(
    _ pass: MTLRenderPassDescriptor, on command: MTLCommandBuffer, source: MTLTexture,
    output: MTLTexture, hud: MTLTexture, drops: [SIMD4<Float>],
    turn: SIMD4<Float> = SIMD4(1, 0, 0, 1)
  ) throws {
    guard let target = pass.colorAttachments[0].texture else { throw HyperBlurError.encoder }
    let viewport = SIMD2(Float(target.width), Float(target.height))
    let w = Float(source.width)
    let h = Float(source.height)
    let ratio = abs(turn.x) < 0.5 ? h / w : w / h
    let display = viewport.x / viewport.y
    let crop = SIMD2(min(1, display / ratio), min(1, ratio / display))
    var params = Viewport(size: viewport, crop: crop, turn: turn)
    let bins = Field.tiles(drops, viewport)
    guard
      let tiles = command.device.makeBuffer(
        bytes: bins, length: bins.count, options: .storageModeShared),
      let encoder = command.makeRenderCommandEncoder(descriptor: pass)
    else { throw HyperBlurError.encoder }
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentBytes(&params, length: MemoryLayout<Viewport>.stride, index: 0)
    drops.withUnsafeBytes {
      encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1)
    }
    encoder.setFragmentBuffer(tiles, offset: 0, index: 2)
    encoder.setFragmentTexture(source, index: 0)
    encoder.setFragmentTexture(output, index: 1)
    encoder.setFragmentTexture(hud, index: 2)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
  }
}

#if HARBOR_REFRESH_PROBE || os(macOS)
  /// Opt-in diagnostic. Never encodes a movie while measuring display cadence.
  /// Keep samples in memory to avoid disk I/O during the test.
  final class FrameTest {
    static let phases = [
      (60, 24, false), (120, 24, false), (120, 24, true), (120, 100, false), (120, 100, true),
      (120, 24, false),
    ]
    struct Sample {
      let group: Int
      let sequence: Int
      let time: Double
      let target: Double
      let panel: Int
      let width: Int
      let height: Int
    }
    private(set) var stage = -1
    private var origin: Double?
    private let file: URL
    var samples = [(Sample, Double)]()
    var finished = false
    init(url: URL) {
      file = url
      samples.reserveCapacity(5000)
    }

    func advance(_ now: Double) -> (fps: Int, count: Int, mps: Bool)? {
      if origin == nil { origin = now }
      let next = Int((now - origin!) / 6)
      guard next != stage else { return nil }
      stage = next
      guard stage < Self.phases.count else { return nil }
      return Self.phases[stage]
    }
    func sample(at now: Double, target: Double, panel: Int, size: CGSize, frame: Int) -> Sample? {
      guard let origin, stage >= 0, stage < Self.phases.count else { return nil }
      let age = now - origin - Double(stage) * 6
      guard age >= 1 else { return nil }
      return Sample(
        group: stage, sequence: frame, time: age, target: target, panel: panel,
        width: Int(size.width), height: Int(size.height))
    }
    func needsSave(_ now: Double) -> Bool {
      !finished && now - (origin ?? now) > Double(Self.phases.count) * 6 + 0.6
    }
    func save() throws {
      finished = true
      var s =
        "segment,requested_fps,display_max_hz,filter,bubbles,width,height,frame,elapsed_s,animation_clock_s,presented_s\n"
      for (row, time) in samples {
        let (rate, count, apple) = Self.phases[row.group]
        s +=
          "\(row.group),\(rate),\(row.panel),\(apple ? "MPS":"HyperBlur"),\(count),\(row.width),\(row.height),\(row.sequence),\(row.time),\(row.target),\(time)\n"
      }
      try Data(s.utf8).write(to: file, options: .withoutOverwriting)
    }
  }
#endif
