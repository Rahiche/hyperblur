import Foundation
import Metal

let baseNames = ["bridge", "fold", "smol", "dual"]
let targets = [12.0, 18, 24, 32, 36, 40, 48, 52, 64, 80]
func study(_ gpu: Engine, _ mode: String) {
  if mode == "matched" {
    matchedImages(gpu)
    return
  }
  if mode == "motion" {
    motion(gpu)
    print("done")
    return
  }
  let reverse = mode == "retake" || mode == "repeat"
  let pilot = mode == "pilot"
  let names =
    (mode == "confirm" || mode == "retake")
    ? ["balanced", "bridge", "smol", "dual"]
    : mode == "ablate" ? ["exact", "bridge", "cut", "smol"] : baseNames
  let sizes = pilot || mode == "ablate" ? [(2732, 2048)] : [(1920, 1080), (2732, 2048)]
  if mode == "confirm" {
    let r = Rivals(gpu, 1024, 128)
    for s in targets { edgeTest(r, "balanced", s, pilot: false) }
    sweepTest(r, "balanced")
    imageTest(gpu, methods: ["balanced"])
    lightTest(gpu, methods: ["balanced"])
  }
  if mode == "ablate" {
    let r = Rivals(gpu, 1024, 128)
    for s in targets { edgeTest(r, "exact", s, pilot: false) }
    sweepTest(r, "exact")
    lightTest(gpu, methods: ["exact"])
  }
  if pilot || mode == "audit" {
    let r = Rivals(gpu, 1024, 128)
    for s in targets {
      for name in names { edgeTest(r, name, s, pilot: pilot) }
      fflush(stdout)
    }
  }
  if mode == "audit" {
    let r = Rivals(gpu, 1024, 128)
    for name in names + ["cut"] { sweepTest(r, name) }
    imageTest(gpu)
    lightTest(gpu)
  }
  if mode != "audit" {
    for (w, h) in sizes {
      autoreleasepool {
        let r = Rivals(gpu, w, h)
        let src = gpu.texture(w, h)
        let dst = gpu.texture(w, h)
        for s in (reverse ? Array(targets.reversed()) : targets) {
          let ops = names.map { r.operation($0, s) }
          let blend = r.levels.match(s)
          print("cal,\(w),\(s),\(blend.0),\(blend.1)")
          let n = names.count
          let warm = pilot ? 6 : 4 * n
          let count = pilot ? 12 : 20 * n
          var samples = [[Double]](repeating: [], count: n)
          for t in 0..<(warm + count) {
            autoreleasepool {
              let phase = Float(t) * 0.033 + (reverse ? 2.57 : 0)
              _ = gpu.timed {
                gpu.draw(
                  $0, src, "scene", SIMD4(phase, 0, 0, 0), first: gpu.photos[reverse ? 1 : 0])
              }
              for slot in 0..<n {
                let k = (t + ((t / n) % 2 == 0 ? slot : n - slot) + (reverse ? 1 : 0)) % n
                let ms = gpu.timed { ops[k]($0, src, dst) }
                if t >= warm { samples[k].append(ms) }
              }
            }
          }
          for k in names.indices {
            let a = samples[k]
            let prefix = "\(w),\(s),\(names[k])"
            print(
              "gpu,\(prefix),\(number(quantile(a))),\(number(quantile(a,0.95))),\(ProcessInfo.processInfo.thermalState.rawValue)"
            )
            if !pilot { print("raw,\(prefix)," + a.map(number).joined(separator: ",")) }
          }
          fflush(stdout)
        }
      }
    }
  }
  print("done")
}

func edgeTest(_ r: Rivals, _ method: String, _ s: Double, pilot: Bool) {
  let gpu = r.gpu
  let src = gpu.texture(r.w, r.h)
  let dst = gpu.texture(r.w, r.h, .rgba16Float, shared: true)
  let op = r.operation(method, s)
  let ref = Reference(s)
  var pixels = [Float16](repeating: 0, count: r.w * 4)
  var cdf = [Double](repeating: 0, count: 768)
  var sum = 0.0
  var peak = 0.0
  var temporal = 0.0
  var prev = [Double](repeating: 0, count: 768)
  let stride = pilot ? 4 : 1
  for i in Swift.stride(from: 0, to: 128, by: stride) {
    let edge = 448 + i
    _ = gpu.timed {
      gpu.draw($0, src, "probe", SIMD4(Float(edge), 64, 0, 0))
      op($0, src, dst)
    }
    pixels.withUnsafeMutableBytes {
      dst.getBytes(
        $0.baseAddress!, bytesPerRow: r.w * 8, from: MTLRegionMake2D(0, 64, r.w, 1), mipmapLevel: 0)
    }
    for j in cdf.indices {
      let x = j - 384
      let v = Double(pixels[(edge + x) * 4])
      cdf[j] += v * Double(stride) / 128
      let e = 255 * (v - ref.value(x, true))
      if i > 0 { temporal = max(temporal, abs(e - prev[j])) }
      prev[j] = e
      sum += abs(e)
      peak = max(peak, abs(e))
    }
  }
  func cross(_ v: Double) -> Double {
    let i = cdf.firstIndex(where: { $0 >= v })!
    return Double(i - 1) + (v - cdf[i - 1]) / (cdf[i] - cdf[i - 1])
  }
  let width = (cross(0.9) - cross(0.1)) / 2.563103
  print(
    "edge,\(s),\(method),\(number(width)),\(number(sum*Double(stride)/(128*768))),\(number(peak)),\(number(temporal))"
  )
}
