import Foundation
import MetalKit

// Upper bound for a dedicated implementation and peak adjacent live pair
// for the actual sequence. Ignore unrelated fields in the lab's cache.
struct Entry {
  let name: String
  let op: Op
  let owned, live: Int
  init(_ name: String, _ op: @escaping Op, _ chain: [MTLTexture]) {
    self.name = name
    self.op = op
    var seen = Set<ObjectIdentifier>()
    owned = chain.filter { seen.insert(ObjectIdentifier($0)).inserted }.reduce(0) {
      $0 + $1.allocatedSize
    }
    live = zip(chain, chain.dropFirst()).map { $0.allocatedSize + $1.allocatedSize }.max() ?? owned
  }
}

func entries(_ r: Rivals, _ tile: Tile, _ s: Double, _ quick: Bool) -> [Entry] {
  let f = r.fold
  var list = [Entry("tile", tile.operation(s), [tile.a, tile.b])]
  if quick { list.append(Entry("quick9", tile.operation(s, quick: true), [tile.a, tile.b])) }
  let low = r.field("low", tile.b.width + 4, tile.b.height + 4)
  let bx = r.field("bx", f.wide.width, low.height)
  list.append(
    Entry("balanced", r.operation("balanced", s), [f.first, f.area, low, bx, f.wide, f.grid]))
  let p = FoldPlan(s)
  for name in ["fold", "compact"] {
    let op = f.prepare(name == "fold" ? .fold : .compact, s)
    var chain = [name == "fold" ? f.first : f.packed, f.area]
    if p.coarse { chain.append(f.small) }
    chain += [p.wide ? f.wideX : p.coarse ? f.narrow : f.intermediate, p.wide ? f.wide : f.grid]
    if p.refine > 0 { chain.append(f.refined) }
    list.append(Entry(name, op, chain))
  }
  #if PRIOR
    let prior = try! r.gpu.previous.plan(width: r.w, height: r.h, strength: Float(s))
    let fields = Mirror(reflecting: prior).children.compactMap { $0.value as? MTLTexture }
    precondition(fields.count == 5)
    list.append(
      Entry(
        "prior", { try! prior.encode($0, from: $1, to: $2) },
        [fields[0], fields[2], fields[3], fields[4], fields[1]]))
  #endif
  r.cache.removeAll()
  for name in ["smol", "dual"] {
    let op = r.operation(name, s)
    let fields = r.cache.values.sorted { $0.width > $1.width }
    list.append(Entry(name, op, fields))
    r.cache.removeAll()
  }
  list.append(Entry("mps", r.operation("mps", s), []))
  return list
}

func systems(_ gpu: Engine, _ mode: String) {
  for key in ["desktopScene", "checkColumns", "gatherImage"] {
    gpu.pipelines[key] = try! gpu.device.makeComputePipelineState(
      function: gpu.library.makeFunction(name: key)!)
  }
  let trial = mode == "trial"
  let reverse = mode == "rerun" || mode == "back" || mode == "reverse"
  let borrow = ["borrow", "reverse", "proof"].contains(mode)
  let extended = ["direct", "back", "inspect"].contains(mode)
  let sizes =
    trial ? [(2732, 2048)] : [(1280, 720), (1920, 1080), (1179, 2556), (2732, 2048), (3840, 2160)]
  let scenes = ["list", "neon", "dots", "bridge", "ramp", "boston", "alpine", "plane"]
  let strengths = [28.0, 40, 56, 80]
  var photos = [1: gpu.photos[0], 6: gpu.photos[1]]
  for (id, key) in [(3, "bay_bridge"), (5, "boston"), (7, "airplane")] {
    if let url = Bundle.main.url(forResource: key, withExtension: "jpg") {
      photos[id] = try! MTKTextureLoader(device: gpu.device).newTexture(
        URL: url, options: [.SRGB: false, .textureUsage: MTLTextureUsage.shaderRead.rawValue])
    }
  }
  for size in sizes.indices {
    let idx = reverse ? sizes.count - 1 - size : size
    let (w, h) = sizes[idx]
    let r = Rivals(gpu, w, h)
    let tile = Tile(gpu, w, h)
    let src = gpu.texture(w, h)
    let dst = gpu.texture(w, h)
    print("io,\(w),\(h),\(src.allocatedSize+dst.allocatedSize)")
    for j in 0..<(trial ? 1 : scenes.count) {
      let id = reverse ? 7 - j : j
      if [3, 5, 7].contains(id) && photos[id] == nil { continue }
      let s = trial ? 40 : strengths[(id + idx) % 4]
      autoreleasepool {
        var ops = entries(r, tile, s, trial)
        if borrow { ops.append(Entry("borrow", r.borrow.operation(s), [r.borrow.a])) }
        if extended {
          let d = r.direct
          ops.append(Entry("direct", d.operation(s), [d.a, d.b]))
        }
        let key = "\(w),\(h),\(scenes[id]),\(Int(s))"
        func input(_ t: Int) {
          _ = gpu.timed { cmd in
            if let photo = photos[id] {
              gpu.draw(cmd, src, "scene", SIMD4(Float(t) * 0.033, 0, 0, 0), first: photo)
            } else {
              gpu.draw(
                cmd, src, "desktopScene", SIMD4(Float(t), Float(id / 2), 0, 0), first: gpu.photos[0]
              )
            }
          }
        }
        let n = ops.count
        let warm = trial ? n : 2 * n
        if mode == "detail" || mode == "inspect" || mode == "proof" {
          detail(gpu, ops, key, s, src, dst, warm, input)
          return
        }
        var samples = [[Double]](repeating: [], count: n)
        let thermal = ProcessInfo.processInfo.thermalState.rawValue
        for t in 0..<(warm + (trial ? 2 : 5) * n) {
          autoreleasepool {
            input(t)
            for i in 0..<n {
              let k = reverse ? (t + n - i) % n : (t + i) % n
              let ms = gpu.timed { ops[k].op($0, src, dst) }
              if t >= warm { samples[k].append(ms) }
            }
          }
        }
        for (i, op) in ops.enumerated() {
          let raw = samples[i].map(number).joined(separator: ",")
          print(
            "block,\(key),\(op.name),\(op.owned),\(op.live),\(thermal),\(ProcessInfo.processInfo.thermalState.rawValue),\(raw)"
          )
        }
        fflush(stdout)
      }
    }
  }
  if mode == "detail" || mode == "inspect" || mode == "proof" {
    measureEdges(gpu, extended, borrow)
  }
  print("done")
}
