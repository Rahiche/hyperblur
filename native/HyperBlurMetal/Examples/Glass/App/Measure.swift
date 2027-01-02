import Foundation
import HyperBlurMetal
import Metal

final class Study {
  let studio: Studio
  let dir: URL
  let confirm: Bool
  let quick: Bool
  var times = "device,width,levels,mask,round,slot,method,gpu_ms,wall_ms,thermal\n"
  var quality = "levels,pose,mask,kind,method,reference,channels,mae,rmse,peak,over2\n"
  init(_ studio: Studio, _ dir: URL, confirm: Bool, quick: Bool = false) {
    self.studio = studio
    self.dir = dir
    self.confirm = confirm
    self.quick = quick
  }
  @discardableResult
  func submit(_ body: (MTLCommandBuffer) throws -> Void) throws -> (Double, Double) {
    let begin = ProcessInfo.processInfo.systemUptime
    let c = studio.queue.makeCommandBuffer()!
    try body(c)
    c.commit()
    c.waitUntilCompleted()
    guard c.status == .completed else { throw c.error ?? HyperBlurError.encoder }
    return (
      (c.gpuEndTime - c.gpuStartTime) * 1000, (ProcessInfo.processInfo.systemUptime - begin) * 1000
    )
  }
  func flush() throws {
    try Data(times.utf8).write(to: dir.appendingPathComponent("times.csv"), options: .atomic)
    try Data(quality.utf8).write(to: dir.appendingPathComponent("quality.csv"), options: .atomic)
  }
  func run() throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let cases: [(Int, Int, Bool)] = [
      (3840, 3, false), (3840, 6, false), (3840, 6, true), (1920, 6, false),
    ]
    let methods: [Method] =
      confirm ? [.pyramid, .fused] : [.fused, .pyramid, .dense, .box, .split]
    let loops = quick ? 10 : confirm ? 240 : 120
    for (w, n, iris) in (confirm ? Array(cases.reversed()) : cases) {
      try autoreleasepool {
        let track = try Track(studio, Format(width: w, n: n))
        let name = iris ? "iris" : "band"
        for j in -(quick ? 5 : 20)..<loops {
          try autoreleasepool {
            let pose = Pose(time: Float(j) * 0.03125 + (confirm ? 0.47 : 0), iris: iris)
            try submit { track.generate($0, pose) }
            let k = methods.count
            let round = j + 1000
            for slot in 0..<k {
              let i = (round + (round / k % 2 == 0 ? slot : k - 1 - slot)) % k
              let m = methods[i]
              let (gpu, wall) = try submit { try track.render($0, pose, m) }
              if j >= 0 {
                let thermal = ProcessInfo.processInfo.thermalState.rawValue
                times +=
                  "\(studio.device.name),\(w),\(n),\(name),\(j),\(slot),\(m.rawValue),\(gpu),\(wall),\(thermal)\n"
              }
            }
          }
        }
        try flush()
      }
    }
    for n in [3, 6] {
      try autoreleasepool {
        let track = try Track(studio, Format(width: 3840, n: n))
        for j in 0..<(quick ? 4 : 10) {
          try autoreleasepool {
            let t = Float(j) * 0.61 + (confirm ? 0.21 : 0.1)
            var pose = Pose(time: t, iris: j % 2 == 1)
            if j == 2 || j == 7 { pose.scene = 2 }
            if j == 3 || j == 8 { pose.scene = 1 }
            try assess(track, pose, j, methods)
            try flush()
          }
        }
      }
    }
  }

  struct ErrorStats {
    var sum = 0.0, squares = 0.0, peak = 0.0
    var count = 0, over = 0
    mutating func add(_ v: Double) {
      let d = abs(v)
      sum += d
      squares += d * d
      peak = max(peak, d)
      count += 1
      if d > 2 { over += 1 }
    }
    var row: String {
      "\(count),\(sum/Double(count)),\(sqrt(squares/Double(count))),\(peak),\(over)"
    }
  }
  func assess(_ t: Track, _ pose: Pose, _ j: Int, _ methods: [Method]) throws {
    let f = t.format
    let bytes = f.width * f.height * 4
    let exact = studio.device.makeBuffer(length: 2048 * 16, options: .storageModeShared)!
    let buffer = studio.device.makeBuffer(length: bytes, options: .storageModeShared)!
    try submit { cmd in
      t.generate(cmd, pose)
      let e = cmd.makeComputeCommandEncoder()!
      e.setComputePipelineState(studio.truth)
      e.setTexture(t.source, index: 0)
      e.setTexture(t.mask, index: 1)
      e.setBuffer(exact, offset: 0, index: 0)
      var b = pose.band
      e.setBytes(&b, length: 16, index: 1)
      e.dispatchThreadgroups(
        MTLSize(width: 64, height: 1, depth: 1),
        threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
      e.endEncoding()
    }
    let oracle = exact.contents().assumingMemoryBound(to: SIMD4<Float>.self)
    var full = [UInt8]()
    for m in [Method.full] + methods {
      try submit { cmd in
        try t.render(cmd, pose, m)
        let copy = cmd.makeBlitCommandEncoder()!
        copy.copy(
          from: t.dest, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
          sourceSize: MTLSize(width: f.width, height: f.height, depth: 1), to: buffer,
          destinationOffset: 0, destinationBytesPerRow: f.width * 4, destinationBytesPerImage: bytes
        )
        copy.endEncoding()
      }
      let b = buffer.contents().assumingMemoryBound(to: UInt8.self)
      if m == .full { full = Array(UnsafeBufferPointer(start: b, count: bytes)) }
      var paired = ErrorStats()
      var ideal = ErrorStats()
      for i in stride(from: 0, to: bytes / 4, by: 17) {
        for c in 0..<3 { paired.add(Double(b[i * 4 + c]) - Double(full[i * 4 + c])) }
      }
      for i in 0..<2048 {
        let v = oracle[i]
        for c in 0..<3 { ideal.add(Double(b[Int(v.w) * 4 + c]) - Double(v[c])) }
      }
      let prefix =
        "\(f.n),\(j),\(pose.iris ? "iris":"band"),\(pose.scene==0 ? "photo":pose.scene==1 ? "edge":"pattern"),\(m.rawValue)"
      quality += "\(prefix),full,\(paired.row)\n\(prefix),gaussian,\(ideal.row)\n"
    }
  }
}
