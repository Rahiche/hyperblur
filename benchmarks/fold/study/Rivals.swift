import Foundation
import Metal

typealias Op = Workspace.Encode

final class Rivals {
  let gpu: Engine
  let w, h: Int
  lazy var fold = Workspace(gpu, w, h)
  var cache = [String: MTLTexture]()
  lazy var borrow = Borrow(gpu, w, h)
  lazy var direct = Tile(gpu, w, h, direct: true)
  lazy var tile = Tile(gpu, w, h)
  lazy var levels = KawaseCurve(size: max(w, 640))
  init(_ gpu: Engine, _ w: Int, _ h: Int) {
    self.gpu = gpu
    self.w = w
    self.h = h
    for name in [
      "tentBalanced", "tentExact", "halveExact", "stimulus", "bridgeX", "bridgeY", "halve", "lift",
      "boxFour", "boxHalf", "boxOdd", "smolPass", "smolExpand", "dkDown", "dkUp",
    ] where gpu.pipelines[name] == nil {
      gpu.pipelines[name] = try! gpu.device.makeComputePipelineState(
        function: gpu.library.makeFunction(name: name)!)
    }
  }
  func field(_ label: String, _ x: Int, _ y: Int) -> MTLTexture {
    let key = "\(label)/\(x)/\(y)"
    if let t = cache[key] { return t }
    let t = gpu.texture(x, y, .rgba16Float)
    cache[key] = t
    return t
  }
  func operation(_ name: String, _ s: Double) -> Op {
    switch name {
    case "direct" where s >= 28: return direct.operation(s)
    case "tile" where s >= 28, "quick9" where s >= 28:
      return tile.operation(s, quick: name == "quick9")
    case "tile", "quick9", "direct": return bridge(s, balanced: true)
    case "smol": return smol(s)
    case "dual": return dual(levels.match(s))
    case "bridge", "cut": return bridge(s, cut: name == "cut")
    case "balanced": return bridge(s, balanced: true)
    case "exact": return bridge(s, exact: true)
    case "mps": return fold.prepare(.mps, s)
    case "fold": return fold.prepare(.fold, s)
    default: fatalError(name)
    }
  }

  func smol(_ sigma: Double) -> Op {
    var x = w
    var y = h
    func next(_ n: Int, _ full: Int) -> Int {
      n > 1 && sigma >= 6 * Double(full) / Double(n) ? (n + 1) / 2 : n
    }
    var steps = [(String, SIMD4<Float>, MTLTexture)]()
    while true {
      var a = next(x, w)
      var b = next(y, h)
      if a == x && b == y { break }
      var shader = "boxOdd"
      if x == 2 * a && y == 2 * b {
        shader = "boxHalf"
        if x == 4 * next(a, w) && y == 4 * next(b, h) {
          a = x / 4
          b = y / 4
          shader = "boxFour"
        }
      }
      let pad: Float = steps.isEmpty ? 0 : 1
      steps.append((shader, SIMD4(Float(x), Float(y), pad, pad), field("box", a + 2, b + 2)))
      x = a
      y = b
    }
    let rx = Double(w) / Double(x)
    let ry = Double(h) / Double(y)
    precondition(rx > 2 && ry > 2)
    func taps(_ scale: Double, _ horizontal: Bool) -> [SIMD4<Float>] {
      let r = sqrt(sigma * sigma - (scale * scale - 1) / 12 - scale * scale / 3) / scale
      func weight(_ j: Int) -> Double {
        let t = Double(j) / r
        return exp(-0.5 * t * t) * FoldPlan.ramp(4 - t)
      }
      let count = min(12, Int(ceil(2 * r)))
      var args = [SIMD4<Float>(horizontal ? 1 : 0, horizontal ? 0 : 1, 1, Float(count))]
      var sum = 1.0
      for j in 1...count {
        let a = weight(2 * j - 1)
        let b = weight(2 * j)
        sum += 2 * (a + b)
        let t = Double(2 * j - 1) + (a + b > 0 ? b / (a + b) : 0)
        args.append(SIMD4(Float(t), Float(a + b), 0, 0))
      }
      args[0].z = Float(1 / sum)
      for j in 1...count { args[j].y /= Float(sum) }
      return args
    }
    let hx = taps(rx, true)
    let hy = taps(ry, false)
    let scratch = field("smol", x + 2, y + 2)
    let low = steps.last!.2
    return { [gpu] cmd, src, dst in
      let e = cmd.makeComputeCommandEncoder()!
      var current = src
      for (key, p, t) in steps {
        var p = p
        e.setBytes(&p, length: 16, index: 0)
        gpu.run(e, key, current, t)
        current = t
      }
      hx.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
      gpu.run(e, "smolPass", current, scratch)
      hy.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
      gpu.run(e, "smolPass", scratch, low)
      var inv = SIMD2(Float(1 / rx), Float(1 / ry))
      e.setBytes(&inv, length: 8, index: 0)
      gpu.run(e, "smolExpand", low, dst)
      e.endEncoding()
    }
  }

  func dual(_ level: (Int, Float)) -> Op {
    let (lo, blend) = level
    let top = blend > 0 ? lo + 1 : lo
    let pyramid = (1...top).map { field("dk", max(1, w >> $0), max(1, h >> $0)) }
    let transition = field("mix", max(1, w >> lo), max(1, h >> lo))
    return { [gpu] cmd, src, dst in
      let e = cmd.makeComputeCommandEncoder()!
      var current = src
      func pass(_ key: String, _ t: MTLTexture, _ f: Float = 1) {
        var p = SIMD4(
          Float(current.width) / Float(t.width), Float(current.height) / Float(t.height), f, 0)
        e.setBytes(&p, length: 16, index: 0)
        gpu.run(e, key, current, t)
        current = t
      }
      for t in pyramid { pass("dkDown", t) }
      if blend > 0 {
        e.setTexture(pyramid[lo - 1], index: 2)
        pass("dkUp", transition, blend)
      }
      // Bind a readable, non-overlapping texture on the no-mix path.
      e.setTexture(src, index: 2)
      for k in (0..<(lo - 1)).reversed() { pass("dkUp", pyramid[k]) }
      pass("dkUp", dst)
      e.endEncoding()
    }
  }
}

// Project the 2D stencils onto a vertical step. Average the aligned edge
// responses over 128 phases. Invert the 10–90 width of the mixture. Only
// the mapping from requested sigma to the upstream radius knob changes.
struct KawaseCurve {
  var edges = [[Double]]()
  static func rescale(_ src: [Double], _ n: Int, _ down: Bool) -> [Double] {
    let scale = Double(src.count) / Double(n)
    func at(_ x: Double) -> Double {
      let k = Int(floor(x))
      if k < 0 { return src[0] }
      if k + 1 >= src.count { return src.last! }
      return src[k] + (src[k + 1] - src[k]) * (x - Double(k))
    }
    return (0..<n).map { i in
      let x = (Double(i) + 0.5) * scale - 0.5
      if down { return 0.5 * at(x) + 0.25 * (at(x - scale / 2) + at(x + scale / 2)) }
      return (2 * at(x) + at(x - 1) + at(x + 1) + 4 * (at(x - 0.5) + at(x + 0.5))) / 12
    }
  }
  init(size: Int) {
    precondition(size >= 640)
    edges = Array(repeating: Array(repeating: 0.0, count: 512), count: 8)
    for k in -64..<64 {
      let edge = size / 2 + k
      var a = (0..<size).map { $0 < edge ? 0.0 : 1.0 }
      for j in 1...7 {
        a = Self.rescale(a, size >> j, true)
        if j < 3 { continue }
        var b = a
        for m in (0..<j).reversed() { b = Self.rescale(b, size >> m, false) }
        for i in 0..<512 { edges[j][i] += b[i + edge - 256] / 128 }
      }
    }
  }
  func match(_ s: Double) -> (Int, Float) {
    // Target the mean CDF at +1.28155 sigma, symmetrized at the left tail.
    let x = 255.5 + 1.2815515655 * s
    let i = Int(x)
    let t = x - Double(i)
    func value(_ j: Int) -> Double {
      let a = edges[j]
      return 0.5 * (1 + (1 - t) * (a[i] - a[511 - i]) + t * (a[i + 1] - a[510 - i]))
    }
    for j in 3...6 {
      let a = value(j)
      let b = value(j + 1)
      if b <= 0.9 && a >= 0.9 { return (j, Float((a - 0.9) / (a - b))) }
    }
    fatalError("Unbracketed Dual Kawase sigma \(s)")
  }
}

extension Rivals {
  // Reuse the original intake, fine workspace, optional subdivision and
  // full-size expansion. Three private smaller grids implement S, G and R.
  func bridge(_ s: Double, cut: Bool = false, exact: Bool = false, balanced: Bool = false) -> Op {
    let p = Bridge(s, cut: cut, balanced: balanced)
    let low = field("low", (w + 15) / 16 + 9, (h + 15) / 16 + 9)
    let x = field("bx", fold.wide.width, low.height)
    return { [gpu, fold] cmd, src, dst in
      let e = cmd.makeComputeCommandEncoder()!
      p.packet.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
      gpu.run(e, balanced ? "tentBalanced" : exact ? "tentExact" : "tent", src, fold.first)
      gpu.run(e, "area", fold.first, fold.area)
      if p.coarse {
        gpu.run(e, (exact || balanced) ? "halveExact" : "halve", fold.area, low)
        gpu.run(e, "bridgeX", low, x)
        gpu.run(e, "bridgeY", x, fold.wide)
        gpu.run(e, "lift", fold.wide, fold.grid)
      } else {
        gpu.run(e, "bridgeX", fold.area, fold.intermediate)
        gpu.run(e, "bridgeY", fold.intermediate, fold.grid)
        if p.smooth > 0 { gpu.run(e, "subdivide", fold.grid, fold.refined) }
      }
      gpu.run(e, "expandGrid", p.smooth > 0 ? fold.refined : fold.grid, dst)
      e.endEncoding()
    }
  }
}
