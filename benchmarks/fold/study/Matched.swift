import Foundation
import Metal

// Evaluate two consecutive *timed* poses (first measured pair after warmup).
// Use all rows, including the top/bottom boundary. Reuse the independent
// full vertical convolution on a 128-column horizontal reference.
func matchedImages(_ gpu: Engine) {
  for key in ["checkColumns", "gatherImage"] {
    gpu.pipelines[key] = try! gpu.device.makeComputePipelineState(
      function: gpu.library.makeFunction(name: key)!)
  }
  for (w, h) in [(1920, 1080), (2732, 2048)] {
    let r = Rivals(gpu, w, h)
    let src = gpu.texture(w, h)
    let dst = gpu.texture(w, h)
    let high = gpu.texture(w, h, .rgba16Float)
    let temp = gpu.texture(128, h, .rgba32Float)
    let sampled = gpu.texture(128, h, .rgba32Float, shared: true)
    let count = 128 * h
    func pixels() -> [Float] {
      var a = Array(repeating: Float(0), count: count * 4)
      a.withUnsafeMutableBytes {
        sampled.getBytes(
          $0.baseAddress!, bytesPerRow: 128 * 16, from: MTLRegionMake2D(0, 0, 128, h),
          mipmapLevel: 0)
      }
      return a
    }
    let names = ["balanced", "fold", "smol", "dual"]
    for photo in 0...1 {
      for s in targets {
        let params = SIMD4(Float(s), photo == 0 ? 0.25 : 0.75, 0, 0)
        var previous = [[Float]](repeating: [], count: names.count)
        for frame in 16...17 {
          let time = Float(frame) * 0.033 + (photo == 1 ? 2.57 : 0)
          _ = gpu.timed {
            gpu.draw($0, src, "scene", SIMD4(time, 0, 0, 0), first: gpu.photos[photo])
            gpu.draw($0, temp, "checkColumns", params, first: src)
            gpu.draw($0, sampled, "referenceAxis", SIMD4(Float(s), 1, 0, 0), first: temp)
          }
          let ref = pixels()
          for (k, name) in names.enumerated() {
            let op = r.operation(name, s)
            func evaluate(_ output: MTLTexture) -> [Float] {
              _ = gpu.timed {
                op($0, src, output)
                gpu.draw($0, sampled, "gatherImage", params, first: output)
              }
              return pixels()
            }
            let bytes = evaluate(dst)
            let precise = evaluate(high)
            var mae = 0.0
            var peak = 0.0
            var sub = 0.0
            var temporal = 0.0
            var error = [Float](repeating: 0, count: ref.count)
            for i in ref.indices where i % 4 != 3 {
              let e = abs(Double(bytes[i] - ref[i]) * 255)
              mae += e
              peak = max(peak, e)
              error[i] = (precise[i] - ref[i]) * 255
              sub += abs(Double(error[i]))
              if frame == 17 { temporal += abs(Double(error[i] - previous[k][i])) }
            }
            previous[k] = error
            let n = Double(count * 3)
            let delta = frame == 17 ? number(temporal / n) : ""
            print(
              "matched,\(w),\(photo),\(frame),\(s),\(name),\(number(mae/n)),\(number(peak)),\(number(sub/n)),\(delta)"
            )
          }
        }
        fflush(stdout)
      }
    }
  }
  print("done")
}
