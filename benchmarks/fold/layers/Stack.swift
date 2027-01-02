import Foundation
import Metal

// Compare the shipping encode, and an equally fused HyperBlur reference.
// Each material samples the same unmodified background at its own radius.
final class Stack {
  let gpu: Engine
  let w, h: Int
  let sigmas = [32.0, 48, 72]
  let r: Rivals
  lazy var source = gpu.texture(w, h)
  struct Plan {
    let prepare: (MTLCommandBuffer, MTLTexture, [SIMD4<Float>]) -> Void
    let fields: [MTLTexture]
    let scale, offset: SIMD4<Float>
    var inPlace = false
  }
  init(_ gpu: Engine, _ w: Int, _ h: Int) {
    self.gpu = gpu
    self.w = w
    self.h = h
    r = Rivals(gpu, w, h)
    var keys = ["paneNine", "backdropUI", "compositeUI", "overUI", "paneX", "paneY", "paneLift"]
    #if PRIOR
      keys += ["hb_tent4", "hb_overlap", "hb_x", "hb_y", "hb_refine"]
    #endif
    for k in keys where gpu.pipelines[k] == nil {
      gpu.pipelines[k] = try! gpu.device.makeComputePipelineState(
        function: gpu.library.makeFunction(name: k)!)
    }
  }
  func make(_ method: String) -> Plan {
    if method.hasSuffix("Over") {
      var plan = make(String(method.dropLast(4)))
      plan.inPlace = true
      return plan
    }
    let g = gpu
    let ones = SIMD4<Float>(repeating: 1)
    if method == "clear" {
      return Plan(
        prepare: { _, _, _ in }, fields: [source, source, source], scale: ones, offset: .zero)
    }
    if ["shared", "fast", "trim", "trimFast"].contains(method) {
      let trim = method.hasPrefix("trim")
      let sx = Float(w) / 1366
      let sy = Float(h) / 1024
      let first = r.fold.first
      let area = r.fold.area
      let low = r.field("low", (w + 15) / 16 + 9, (h + 15) / 16 + 9)
      let wide = r.fold.wide
      let bx = r.field("bx", wide.width, low.height)
      let grids = sigmas.map { _ in g.texture((w + 7) / 8 + 3, (h + 7) / 8 + 3, .rgba16Float) }
      let fast = method == "fast" || method == "trimFast"
      // The nine-read intake has 1.75 variance vs 2.7578125 for balanced.
      let plans = sigmas.map {
        Bridge(sqrt($0 * $0 + (fast ? 1.0078125 : 0)), balanced: true).packet
      }
      return Plan(
        prepare: { cmd, src, panels in
          let e = cmd.makeComputeCommandEncoder()!
          g.run(e, fast ? "paneNine" : "tentBalanced", src, first)
          g.run(e, "area", first, area)
          g.run(e, "halveExact", area, low)
          for (j, p) in plans.enumerated() {
            p.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
            if trim {
              let rect = panels[2 + j]
              // A conservative guard for coverage, interpolation and lift.
              let x = max(0, Int((rect.x - rect.z - 2) * sx) / 8)
              let y = max(0, Int((rect.y - rect.w - 2) * sy) / 8)
              let endX = min(grids[j].width, Int((rect.x + rect.z + 2) * sx) / 8 + 4)
              let endY = min(grids[j].height, Int((rect.y + rect.w + 2) * sy) / 8 + 4)
              let left = x / 2
              let top = y / 2
              let right = min(wide.width, endX / 2 + 3)
              let bottom = min(wide.height, endY / 2 + 3)
              func region(
                _ name: String, _ src: MTLTexture, _ dst: MTLTexture, _ x0: Int, _ y0: Int,
                _ x1: Int, _ y1: Int
              ) {
                var origin = SIMD2(UInt32(x0), UInt32(y0))
                e.setBytes(&origin, length: 8, index: 1)
                e.setComputePipelineState(g.pipelines[name]!)
                e.setTexture(src, index: 0)
                e.setTexture(dst, index: 1)
                e.dispatchThreads(
                  MTLSize(width: x1 - x0, height: y1 - y0, depth: 1),
                  threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
              }
              region("paneX", low, bx, left, 0, right, bx.height)
              region("paneY", bx, wide, left, top, right, bottom)
              region("paneLift", wide, grids[j], x, y, endX, endY)
              continue
            }
            g.run(e, "bridgeX", low, bx)
            g.run(e, "bridgeY", bx, wide)
            g.run(e, "lift", wide, grids[j])
          }
          e.endEncoding()
        }, fields: grids, scale: ones * 0.125, offset: ones * 1.5)
    }
    #if PRIOR
      if method == "priorShared" {
        // Read only existing plan data. No changes to the native package.
        let bundles = sigmas.map { s -> ([String: MTLTexture], [SIMD2<Float>], Float) in
          let plan = try! g.previous.plan(width: w, height: h, strength: Float(s))
          let properties = Dictionary(
            uniqueKeysWithValues: Mirror(reflecting: plan).children.map { ($0.label!, $0.value) })
          return (
            properties.compactMapValues { $0 as? MTLTexture },
            properties["taps"] as! [SIMD2<Float>], properties["inverse"] as! Float
          )
        }
        let first = bundles[0].0["first"]!
        let area = bundles[0].0["area"]!
        return Plan(
          prepare: { cmd, src, _ in
            let e = cmd.makeComputeCommandEncoder()!
            g.run(e, "hb_tent4", src, first)
            g.run(e, "hb_overlap", first, area)
            for (fields, taps, _) in bundles {
              taps.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
              g.run(e, "hb_x", area, fields["horizontal"]!)
              g.run(e, "hb_y", fields["horizontal"]!, fields["grid"]!)
              g.run(e, "hb_refine", fields["grid"]!, fields["refined"]!)
            }
            e.endEncoding()
          }, fields: bundles.map { $0.0["refined"]! },
          scale: SIMD4(bundles[0].2, bundles[1].2, bundles[2].2, 1), offset: ones * 0.5)
      }
    #endif
    let fields = sigmas.map { _ in g.texture(w, h) }
    let ops = sigmas.map { s -> Op in
      #if PRIOR
        if method == "prior" { return r.fold.prepare(.prior, s) }
      #endif
      if method == "borrow" { return r.borrow.operation(s) }
      if method == "compact" { return r.fold.prepare(.compact, s) }
      return r.operation(method, s)
    }
    return Plan(
      prepare: { cmd, src, _ in
        for j in ops.indices { ops[j](cmd, src, fields[j]) }
      }, fields: fields, scale: ones, offset: .zero)
  }
  func draw(_ cmd: MTLCommandBuffer, _ plan: Plan, _ frame: Int, _ dst: MTLTexture) {
    let t = Float(frame % 600) * Float.pi / 300
    let p = SIMD4<Float>(
      0.12 + 0.11 * sin(t), 0.12 + 0.11 * cos(t), Float(frame % 600) * 1.16, 680 + 370 * sin(t * 2))
    let input = plan.inPlace ? dst : source
    gpu.draw(cmd, input, "backdropUI", p, first: gpu.photos[(frame / 300) % 2])
    let panels: [SIMD4<Float>] = [
      plan.scale, plan.offset, SIMD4(280 + 100 * sin(t), 460, 214, 363),
      SIMD4(783, 368 + 95 * cos(t), 375, 214), SIMD4(945 + 112 * cos(2 * t), 739, 302, 177),
    ]
    plan.prepare(cmd, input, panels)
    let e = cmd.makeComputeCommandEncoder()!
    panels.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
    if plan.inPlace {
      e.setComputePipelineState(gpu.pipelines["overUI"]!)
      e.setTexture(dst, index: 0)
      for i in 0..<3 { e.setTexture(plan.fields[i], index: i + 1) }
      e.dispatchThreads(
        MTLSize(width: w, height: h, depth: 1),
        threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
    } else {
      for i in 0..<3 { e.setTexture(plan.fields[i], index: i + 2) }
      gpu.run(e, "compositeUI", source, dst)
    }
    e.endEncoding()
  }
}
