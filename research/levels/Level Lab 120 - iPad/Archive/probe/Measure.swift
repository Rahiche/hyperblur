import Foundation

struct Load: Equatable {
  let width: Int
  let grid: Int
  init(_ grid: Int, _ width: Int = 3840) {
    self.grid = grid
    self.width = width
  }
  var setting: Setting { Setting(w: grid, width: width) }
  var label: String { "\(width==3840 ? "4K":"1080p")  ·  \(setting.label)" }
}
struct Block {
  let load: Load
  let mode: Version
}
struct SequencePlan {
  #if FIELD
    static let featured = Load(1024, 1920)
  #elseif LIGHT
    static let featured = Load(704, 3840)
  #elseif SURVEY || VALIDATE || REVERSE
    static let featured = Load(768, 3840)
  #else
    static let featured = Load(992, 1920)
  #endif
  let warm, seconds: Double
  let groups: [Block]
  static func sweep() -> SequencePlan {
    let sizes = [512, 640, 768, 896, 1024, 1152, 576, 704, 832, 960, 1088]
    let p = sizes.enumerated().flatMap { i, n in
      (i % 2 == 0 ? [Version.baseline, .compact] : [.compact, .baseline]).map {
        Block(load: Load(n), mode: $0)
      }
    }
    return SequencePlan(warm: 0.72, seconds: 2.1, groups: p)
  }
  static func abba(_ f: Load, reverse: Bool = false, seconds: Double = 4) -> SequencePlan {
    let v: [Version] =
      reverse
      ? [.compact, .baseline, .baseline, .compact] : [.baseline, .compact, .compact, .baseline]
    return SequencePlan(warm: 1.05, seconds: seconds, groups: v.map { Block(load: f, mode: $0) })
  }
  static func lab() -> SequencePlan {
    #if SURVEY
      return sweep()
    #elseif WARMED
      return SequencePlan(warm: 5, seconds: 5, groups: abba(featured, reverse: true).groups)
    #elseif CONFIRM
      return SequencePlan(warm: 5, seconds: 5, groups: abba(featured).groups)
    #elseif HD
      let sizes = [832, 896, 960, 1024, 1088, 1152, 864, 928, 992, 1056, 1120]
      let groups = sizes.enumerated().flatMap { i, n in
        (i % 2 == 0 ? [Version.baseline, .compact] : [.compact, .baseline]).map {
          Block(load: Load(n, 1920), mode: $0)
        }
      }
      return SequencePlan(warm: 0.9, seconds: 2.35, groups: groups)
    #elseif FIELD || LIGHT
      #if FLIP
        let flip = true
      #else
        let flip = false
      #endif
      var seq = abba(featured, reverse: flip).groups
      #if FIELD
        let two = Load(1008, 1920)
        let three = Load(992, 1920)
      #else
        let two = Load(688, 3840)
        let three = Load(672, 3840)
      #endif
      seq += abba(two, reverse: !flip).groups
      seq += abba(three, reverse: flip).groups
      return SequencePlan(warm: 1, seconds: 3.0, groups: seq)
    #elseif VALIDATE || REVERSE
      #if REVERSE
        let rev = true
      #else
        let rev = false
      #endif
      let near = featured.grid
      let sizes = rev ? [near + 16, near, near - 16] : [near - 16, near, near + 16]
      var modes = [Block]()
      for (j, g) in sizes.enumerated() {
        let p = abba(Load(g, featured.width), reverse: ((j % 2 == 0) != rev))
        modes += p.groups
      }
      return SequencePlan(warm: 1.05, seconds: 4, groups: modes)
    #elseif ENDURANCE
      let a = abba(featured, reverse: false)
      let b = abba(featured, reverse: true)
      return SequencePlan(warm: 1.05, seconds: 8, groups: a.groups + b.groups)
    #else
      return abba(featured)
    #endif
  }
}
final class Event {
  let section: Int, block: Block
  let width, height, hz, temperature, bytes: Int
  let elapsed, target, issued: Double
  var presented = 0.0, start = 0.0, end = 0.0
  init(
    _ id: Int, _ b: Block, _ w: Int, _ h: Int, _ max: Int, _ thermal: Int, _ m: Int, _ t: Double,
    _ goal: Double, _ now: Double
  ) {
    section = id
    block = b
    width = w
    height = h
    hz = max
    temperature = thermal
    bytes = m
    elapsed = t
    target = goal
    issued = now
  }
  var row: String {
    let f = block.load.setting
    return
      "\(section),\(block.mode.bits),\(block.mode.count),\(f.width),\(f.height),\(f.w),\(f.h),\(width),\(height),\(hz),\(temperature),\(bytes),\(elapsed),\(target),\(issued),\(presented),\(start),\(end)"
  }
}
final class Trial {
  let config: SequencePlan, folder: URL?
  var epoch: Double?, events = [Event](), current = -1
  var callbacks = [Int: Int](), backpressure = [Int: Int](), noDrawable = [Int: Int](), errors = 0
  init(_ s: SequencePlan, _ dest: URL?) {
    config = s
    folder = dest
    events.reserveCapacity(12000)
  }
  func summary(_ which: Version) -> String {
    var count = 0
    var time = 0.0
    var gaps = 0
    for (i, b) in config.groups.enumerated() where b.mode == which {
      let ts = events.filter { $0.section == i && $0.presented > 0 }.map(\.presented).sorted()
      if ts.count < 2 { continue }
      count += ts.count - 1
      time += ts.last! - ts.first!
      gaps += zip(ts, ts.dropFirst()).filter { $1 - $0 > 1.25 / 120 }.count
    }
    if time == 0 { return "No samples" }
    if (events.first?.hz ?? 60) < 120 { return "\(fmt(Double(count)/time,2)) fps" }
    return "\(fmt(Double(count)/time,2)) fps  ·  \(gaps) long gaps"
  }
  func save(_ gpu: String) throws {
    guard let folder else { return }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func write(_ s: String, _ file: String) throws {
      try s.write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }
    var model = utsname()
    uname(&model)
    let name = withUnsafeBytes(of: &model.machine) {
      String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
    }
    try write(
      "\(name)\n\(gpu)\n\(ProcessInfo.processInfo.operatingSystemVersionString)\nwarm=\(config.warm) sample=\(config.seconds) errors=\(errors)\n",
      "device.txt")
    var sums = "block,bits,levels,output,grid,callbacks,backpressure,noDrawable\n"
    for (i, b) in config.groups.enumerated() {
      sums +=
        "\(i),\(b.mode.bits),\(b.mode.count),\(b.load.width),\(b.load.grid),\(callbacks[i,default:0]),\(backpressure[i,default:0]),\(noDrawable[i,default:0])\n"
    }
    try write(sums, "blocks.csv")
    let header =
      "block,bits,levels,width,height,gridW,gridH,drawableW,drawableH,screenHz,thermal,stackBytes,elapsed,target,issued,presented,gpuStart,gpuEnd\n"
    try write(header + events.map(\.row).joined(separator: "\n") + "\n", "frames.csv")
  }
}

#if os(iOS) && !PHONE_LAB && !targetEnvironment(simulator)
  extension SequencePlan {
    // A locally signed build can collect the same data through devicectl.
    static func tethered() -> (SequencePlan, URL)? {
      let env = ProcessInfo.processInfo.environment
      guard let name = env["PACE_RUN"], !name.isEmpty, name.count <= 32,
        name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" })
      else { return nil }
      let dest = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Trials").appendingPathComponent(name)
      guard !FileManager.default.fileExists(atPath: dest.path) else { return nil }
      let output = env["PACE_WIDTH"] == "3840" ? 3840 : 1920
      let grids = (env["PACE_GRIDS"] ?? "992").split(separator: ",").compactMap { Int($0) }
      guard !grids.isEmpty, grids.count <= 14,
        grids.allSatisfy({ $0 >= 480 && $0 <= 1440 && $0 % 16 == 0 })
      else { return nil }
      var groups = [Block]()
      let survey = env["PACE_SWEEP"] == "1"
      for (j, grid) in grids.enumerated() {
        let flip = (env["PACE_REVERSE"] == "1") != (j % 2 == 1)
        let run = abba(Load(grid, output), reverse: flip)
        groups += run.groups.prefix(survey ? 2 : 4)
      }
      let seconds = min(10, max(2, Double(env["PACE_SECONDS"] ?? "") ?? (survey ? 2.25 : 4)))
      return (SequencePlan(warm: survey ? 0.8 : 1.05, seconds: seconds, groups: groups), dest)
    }
  }
#endif
