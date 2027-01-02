import Foundation
import MetalKit

struct Sample {
  let phase: String, index: Int, slot: Int, version: Version, count: Int, start: Double, end: Double
  var ms: Double { (end - start) * 1000 / Double(count) }
}
struct Bench {
  let f: Setting, bytes: [Int], samples: [Sample]
  func time(_ phase: String, _ v: Version) -> Double {
    median(samples.filter { $0.phase == phase && $0.version == v }.map(\.ms))
  }
  var csv: String {
    samples.map {
      "\(f.id),\($0.phase),\($0.index),\($0.slot),\($0.version.bits),\($0.version.count),\($0.count),\($0.start),\($0.end),\($0.ms)\n"
    }.joined()
  }
  var sizes: String {
    "\(f.id),\(f.w),\(f.h)," + bytes.map(String.init).joined(separator: ",") + "\n"
  }
}

// A repeat is a matched pose. Each of the 6 permutations is used once every 6
// complete-pipeline repeats. There is only one outstanding GPU command buffer.
func measure(
  _ engine: Engine, _ f: Setting, _ n: Int, _ reverse: Bool, _ dir: URL?, _ stills: Bool,
  progress: (String) -> Void
) throws -> Bench {
  let frame = try Frame(engine, f)
  let a = try frame.stack(.baseline)
  let b = try frame.stack(.compact)
  let bytes = [
    a.fields.allocatedSize, b.fields.allocatedSize, a.horizontal.allocatedSize,
    b.horizontal.allocatedSize, frame.src.allocatedSize, frame.grid.allocatedSize,
    frame.out.allocatedSize,
  ]
  var rows = [Sample]()
  let A = Version.baseline
  let B = Version.compact
  let C = Version.control
  let all = [[A, B, C], [C, B, A], [B, C, A], [A, C, B], [C, A, B], [B, A, C]]
  let stages = ["build", "frame"]
  for stage in (reverse ? Array(stages.reversed()) : stages) {
    let full = stage == "frame"
    let k = full ? 1 : f.batch
    progress(full ? "Rendering matched frames" : "Building the blur levels")
    for i in -12..<n {
      let pose = Pose(Double(i + 12) * 0.147)
      var order =
        full ? all[(i + 12) % 6] : ((i + 12) % 4 == 0 || (i + 12) % 4 == 3 ? [A, B] : [B, A])
      if reverse { order.reverse() }
      if !full {
        try autoreleasepool {
          let c = try engine.cmd()
          try frame.prepare(c, pose)
          try engine.wait(c)
        }
      }
      for (slot, v) in order.enumerated() {
        try autoreleasepool {
          let c = try engine.cmd()
          let stack = v.count == 7 ? a : b
          if full {
            try frame.prepare(c, pose)
            try frame.render(c, pose, v, stack)
          } else {
            for _ in 0..<k { try stack.build(engine, c, frame.grid, v) }
          }
          try engine.wait(c)
          if i >= 0 {
            rows.append(
              Sample(
                phase: stage, index: i, slot: slot, version: v, count: k, start: c.gpuStartTime,
                end: c.gpuEndTime))
          }
        }
      }
    }
  }
  if let dir {
    let row = try snapshots(frame, a, b, dir, stills && f == Setting.presets[reverse ? 1 : 0])
    try row.write(
      to: dir.appendingPathComponent("quality-\(f.id).csv"), atomically: true, encoding: .utf8)
  }
  return Bench(f: f, bytes: bytes, samples: rows)
}
func suite(_ e: Engine, _ dir: URL, _ reverse: Bool, _ n: Int, progress: (String) -> Void) throws {
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  func write(_ text: String, _ name: String) throws {
    try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
  }
  var model = utsname()
  uname(&model)
  let name = withUnsafeBytes(of: &model.machine) {
    String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
  }
  var env =
    "\(name)\n\(e.device.name)\n\(ProcessInfo.processInfo.operatingSystemVersionString)\nreverse=\(reverse)\n"
  env += "inputs=\(e.city.width)x\(e.city.height) and \(e.alps.width)x\(e.alps.height)\n"
  try write(env, "device.txt")
  try write(Witness.run(e), "probe.csv")
  var rows = "case,stage,pair,slot,bits,levels,batch,start,end,ms\n"
  var mem = "case,w,h,bank7,bank6,temp7,temp6,source,grid,output\n"
  let cases = reverse ? Array(Setting.presets.reversed()) : Setting.presets
  for f in cases {
    try autoreleasepool {
      let initial = ProcessInfo.processInfo.thermalState.rawValue
      let b = try measure(e, f, n, reverse, dir, true) { progress("\(f.label)  •  \($0)") }
      rows += b.csv
      mem += b.sizes
      env += "\(f.id) thermalState \(initial) to \(ProcessInfo.processInfo.thermalState.rawValue)\n"
      try write(mem, "memory.csv")
      try write(rows, "timing.csv")
      try write(env, "device.txt")
    }
  }
}
