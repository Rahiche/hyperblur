import Foundation
import Metal

func number(_ value: Double) -> String { String(format: "%.6f", value) }
func quantile(_ values: [Double], _ q: Double = 0.5) -> Double {
  let a = values.sorted()
  return a[max(0, Int(ceil(q * Double(a.count))) - 1)]
}

func width(
  _ gpu: Engine, _ workspace: Workspace, _ src: MTLTexture, _ dst: MTLTexture, _ method: Method,
  _ sigma: Double
) -> Double {
  let encode = workspace.prepare(method, sigma)
  _ = gpu.timed { encode($0, src, dst) }
  var bytes = [UInt8](repeating: 0, count: 4 * src.width)
  bytes.withUnsafeMutableBytes {
    dst.getBytes(
      $0.baseAddress!, bytesPerRow: $0.count,
      from: MTLRegionMake2D(0, src.height / 2, src.width, 1), mipmapLevel: 0)
  }
  func crossing(_ level: Double) -> Double {
    for i in 1..<src.width {
      let a = Double(bytes[i * 4 - 2])
      let b = Double(bytes[i * 4 + 2])
      if b >= level { return Double(i - 1) + (level - a) / (b - a) }
    }
    fatalError("No step")
  }
  return (crossing(229.5) - crossing(25.5)) / 2.563103
}

func benchmark(_ mode: String) {
  let gpu = Engine()

  print("device,\(gpu.device.name),\(ProcessInfo.processInfo.operatingSystemVersionString),\(mode)")
  if mode == "layercheck" || mode == "tune" {
    checkLayers(gpu, mode == "tune")
    return
  }
  if mode == "drift" {
    drift(gpu)
    return
  }
  if [
    "systems", "detail", "trial", "rerun", "direct", "back", "inspect", "borrow", "reverse",
    "proof",
  ].contains(mode) {
    systems(gpu, mode)
    return
  }
  if ["pilot", "race", "audit", "repeat", "ablate", "confirm", "motion", "retake", "matched"]
    .contains(mode)
  {
    study(gpu, mode)
    return
  }
  let quick = mode == "quick"
  let methods = Method.allCases
  var times = [Double]()
  var checksum: Float = 0
  for k in 0..<1100 {
    let sigma = 12.0 + 68.0 * Double(k % 500) / 499.0
    let start = DispatchTime.now().uptimeNanoseconds
    let plan = FoldPlan(sigma)
    let end = DispatchTime.now().uptimeNanoseconds
    checksum += plan.pairs[plan.count / 2].y
    if k >= 100 { times.append(Double(end - start) / 1000) }
  }
  print("plan,\(number(quantile(times))),\(number(quantile(times,0.95))),\(checksum)")
  let strengths = [12.0, 24, 36, 40, 52, 64, 80]
  let test = Workspace(gpu, 1024, 256)
  let step = gpu.texture(test.w, test.h)
  let read = gpu.texture(test.w, test.h, shared: true)
  _ = gpu.timed { gpu.draw($0, step, "probe", SIMD4(512, 128, 0, 0)) }
  for sigma in strengths {
    var calibrated = sigma
    for method in methods {
      var arg = sigma
      var effective = width(gpu, test, step, read, method, arg)
      if method == .mps {
        for _ in 0..<3 {
          let trial = arg * sigma / effective
          let spread = width(gpu, test, step, read, method, trial)
          if abs(spread - sigma) >= abs(effective - sigma) { break }
          arg = trial
          effective = spread
        }
        calibrated = arg
      }
      print("spread,\(Int(sigma)),\(method.rawValue),\(number(arg)),\(number(effective))")
    }
    if mode == "quality" { continue }
    for (w, h) in quick ? [(2732, 2048)] : [(1920, 1080), (2732, 2048)] {
      autoreleasepool {
        let ws = Workspace(gpu, w, h)
        let src = gpu.texture(w, h)
        let dst = gpu.texture(w, h)
        let operations = methods.map { ws.prepare($0, $0 == .mps ? calibrated : sigma) }
        var samples = [[Double]](repeating: [], count: methods.count)
        let warm = quick ? 4 : 16
        for round in 0..<(quick ? 16 : 96) {
          autoreleasepool {
            _ = gpu.timed { gpu.draw($0, src, "scene", SIMD4(Float(round) * 0.033, 0, 0, 0)) }
            for slot in methods.indices {
              let n = methods.count
              let k = (round + (round / n % 2 == 0 ? slot : n - slot)) % n
              let ms = gpu.timed { operations[k]($0, src, dst) }
              if round >= warm { samples[k].append(ms) }
            }
          }
        }
        for k in methods.indices {
          let times = samples[k]
          let lead = "\(w)x\(h),\(Int(sigma)),\(methods[k].rawValue)"
          print(
            "time,\(lead),\(number(quantile(times))),\(number(quantile(times,0.95))),\(methodBytes(methods[k],ws)),\(ProcessInfo.processInfo.thermalState.rawValue)"
          )
          if !quick { print("samples,\(lead)," + times.map(number).joined(separator: ",")) }
        }
        fflush(stdout)
      }
    }
  }
  if mode == "quality" { quality(gpu) }
  print("done")
}

// Only the grids belonging to the selected variant, including those held for
// potential strength changes. Other filters manage their own storage.
func methodBytes(_ method: Method, _ ws: Workspace) -> Int {
  if method == .fold { return ws.bytes }
  if method == .compact { return ws.bytes - ws.first.allocatedSize + ws.packed.allocatedSize }
  return 0
}
