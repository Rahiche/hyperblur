import Foundation

final class Row {
  let block: Int
  let config: Segment
  let hz, w, h: Int
  let elapsed, target: Double
  var stamp, gpu: Double?
  init(
    _ block: Int, _ config: Segment, _ hz: Int, _ w: Int, _ h: Int, _ elapsed: Double,
    _ target: Double
  ) {
    self.block = block
    self.config = config
    self.hz = hz
    self.w = w
    self.h = h
    self.elapsed = elapsed
    self.target = target
  }

  static func write(_ rows: [Row], _ url: URL) throws {
    var lines = [
      "block,method,width,height,levels,hz,drawable_w,drawable_h,elapsed_s,target_s,presented_s,gpu_ms"
    ]
    for r in rows {
      let cfg = r.config
      let f = cfg.format
      let stamp = r.stamp.map { String($0) } ?? ""
      let gpu = r.gpu.map { String($0) } ?? ""
      lines.append(
        "\(r.block),\(cfg.method.rawValue),\(f.width),\(f.height),\(f.n),\(r.hz),\(r.w),\(r.h),\(r.elapsed),\(r.target),\(stamp),\(gpu)"
      )
    }
    try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
  }
}
