import Foundation
import Metal

func format(_ x: Double, _ digits: Int = 3) -> String {
  String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), digits, x)
}

func percentile(_ a: [Double], _ f: Double) -> Double {
  let b = a.sorted()
  if f == 0.5 { return 0.5 * (b[(b.count - 1) / 2] + b[b.count / 2]) }
  return b[max(0, Int(ceil(f * Double(b.count))) - 1)]
}

struct Score: Identifiable {
  let method: Method
  let median, p95, spread: Double
  var id: String { method.rawValue }
}
struct Result {
  let scores: [Score]
  let csv: String
  static let header =
    "seed,width,height,strength,round,position,frame,method,setting,edge0,edge3,edge5,edge7,gpu_ms,host_ms\n"
}

func sceneInputs(_ g: GPU, _ s: Size, scene: Scene? = nil, url: URL? = nil) throws -> [MTLTexture] {
  try (0..<4).map { i in
    try autoreleasepool {
      let choice = scene ?? [Scene.tokyo, .alpine, .lights, .tokyo][i]
      return try g.upload(s, choice.pixels(s, shift: Double(i * 7 - 10), url: url))
    }
  }
}

// A round processes the same frame once per method. Each group of n rounds
// balances each method across all n positions, then reshuffles. All GPU times
// include final expansion and exclude CPU image preparation and readback.
// Stream also includes GPU motion and the final full-size wipe composite.
func measure(
  _ g: GPU, _ s: Size, _ strength: Int, inputs: [MTLTexture],
  methods: [Method] = Method.main, seed: UInt64, rounds: Int, serial: Bool = false,
  verifyChange: Bool = true, streaming: Bool = false
) throws -> Result {
  let matches = try calibrate(g, s, Float(strength), methods)
  let n = matches.count
  let output = try g.texture(s)
  let stream = streaming ? try Stream(g, s) : nil
  let warmup = n * ((12 + n - 1) / n)
  var rng = Generator(state: seed)
  var order = Array(0..<n)
  var offsets = order
  var records = [[Double]](repeating: [], count: n)
  var csv = ""
  for t in 0..<(warmup + rounds) {
    try autoreleasepool {
      if t % n == 0 {
        order.shuffle(using: &rng)
        offsets.shuffle(using: &rng)
      }
      let frame = streaming ? t : t % inputs.count
      var commands = [(Int, MTLCommandBuffer, Double)]()
      for p in 0..<n {
        let index = order[(p + offsets[t % n]) % n]
        let start = ProcessInfo.processInfo.systemUptime
        let cmd = try g.submit { c in
          let op = matches[index].operation
          if let stream {
            try stream.encode(c, inputs[0], output, t, op)
          } else {
            try op(c, inputs[frame], output)
          }
        }
        if serial { try g.finish(cmd) }
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        commands.append((index, cmd, elapsed))
      }
      for (p, entry) in commands.enumerated() {
        let (i, cmd, elapsed) = entry
        let time = try g.finish(cmd)
        if t < warmup { continue }
        let match = matches[i]
        records[i].append(time)
        let fields = [
          String(seed), String(s.w), String(s.h), String(strength), String(t - warmup),
          String(p), String(frame), match.method.rawValue, String(match.setting),
        ]
        csv +=
          (fields + match.widths.map { format($0, 4) } + [format(time, 6), format(elapsed, 6)])
          .joined(separator: ",") + "\n"
      }
    }
  }
  // Verify that the entire path, including CI, responds to changing inputs.
  for match in matches {
    try autoreleasepool {
      func sample(_ i: Int) throws -> [UInt32] {
        if let stream {
          try g.finish(
            g.submit { try stream.encode($0, inputs[0], output, 30 * i, match.operation) })
          return try g.pixels(output)
        }
        return try g.run(match.operation, inputs[i], output)
      }
      let a = try sample(0)
      let b = try sample(1)
      if verifyChange {
        let begin = s.w * s.h / 2 + s.w / 2
        guard a[begin..<(begin + s.w / 3)] != b[begin..<(begin + s.w / 3)] else {
          throw Failure.image
        }
      }
      guard (a[s.w * s.h / 2] >> 24) == 255, (b[s.w * s.h / 2] >> 24) == 255 else {
        throw Failure.image
      }
    }
  }
  let scores = matches.indices.map { i in
    Score(
      method: matches[i].method, median: percentile(records[i], 0.5),
      p95: percentile(records[i], 0.95), spread: matches[i].spread)
  }
  return Result(scores: scores, csv: csv)
}

func benchmark(_ gpu: GPU, _ url: URL, seed: UInt64, mode: String) throws {
  var csv = Result.header
  var rng = Generator(state: seed)
  let wide = mode == "controls"
  let variants = mode == "variants"
  let methods =
    wide ? Method.main + [.ciHalf, .box, .tent] : variants ? Method.trials : Method.main
  print(
    "GPU", gpu.device.name, ProcessInfo.processInfo.operatingSystemVersionString, mode, "seed", seed
  )
  for s in [Size.hd, Size.uhd].shuffled(using: &rng) {
    try autoreleasepool {
      let inputs = try sceneInputs(gpu, s)
      for strength in [16, 32, 64].shuffled(using: &rng) {
        try autoreleasepool {
          let result = try measure(
            gpu, s, strength, inputs: inputs, methods: methods, seed: seed,
            rounds: wide ? 36 : variants ? 49 : mode == "serial" ? 60 : 120,
            serial: mode == "serial", streaming: mode == "stream")
          print(
            s.name, strength,
            result.scores.map {
              "\($0.id) \(format($0.median))/\(format($0.p95)) [\(format($0.spread,1))]"
            }.joined(separator: "  "))
          fflush(stdout)
          csv += result.csv
        }
      }
    }
  }
  try csv.write(to: url, atomically: true, encoding: .utf8)
}
