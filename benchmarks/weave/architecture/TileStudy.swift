import FlutterMacOS

// Keep native measurements separate from Flutter's FrameTiming and the
// separate opt-in live logger. No tracing of Flutter command buffers here.
private final class TileStudy {
  static let methods = [
    "pyramid", "gather", "linearGroup", "tileStore", "onTile", "manyOnTile", "inlineLinear",
  ]
  private let work = DispatchQueue(label: "org.hyperblur.tile-study", qos: .userInitiated)
  private var lab: AppleTiles?

  private var stream: TileOutput?
  private var textureId: Int64?
  func install(_ controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "weave/tiles", binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [self, weak controller] call, reply in
      guard let engine = controller?.engine else {
        reply(FlutterMethodNotImplemented)
        return
      }
      if call.method == "close" {
        if let id = textureId { engine.unregisterTexture(id) }
        textureId = nil
        let counts = stream?.counts()
        stream = nil
        work.async { [self] in lab = nil }
        reply(counts)
        return
      }
      if call.method == "open" {
        guard let lab = lab, let out = try? TileOutput(lab) else {
          reply(FlutterError(code: "stream", message: "No texture", details: nil))
          return
        }
        if let id = textureId { engine.unregisterTexture(id) }
        let id = engine.register(out)
        stream = out
        textureId = id
        reply(id)
        return
      }
      let out = stream
      if call.method == "next", let id = textureId, let out = out,
        let params = call.arguments as? [String: Any],
        let m = params["method"] as? String, Self.methods.contains(m), let x = params["x"] as? Int,
        x >= 0
      {
        work.async { [self] in
          do {
            guard let l = lab else { throw TileError.invalidInput }
            let duration = try out.render(l, m, SIMD2(UInt32(x % l.w), 0))
            DispatchQueue.main.async { [self] in
              if textureId == id { engine.textureFrameAvailable(id) }
              reply(duration)
            }
          } catch {
            DispatchQueue.main.async {
              reply(FlutterError(code: "frame", message: String(describing: error), details: nil))
            }
          }
        }
        return
      }
      work.async { [self] in
        do {
          guard let params = call.arguments as? [String: Any] else { throw TileError.invalidInput }
          let value = try invoke(call.method, params)
          DispatchQueue.main.async { reply(value) }
        } catch {
          DispatchQueue.main.async {
            reply(FlutterError(code: "tiles", message: String(describing: error), details: nil))
          }
        }
      }
    }
  }

  private func invoke(_ method: String, _ params: [String: Any]) throws -> Any {
    if method == "start" {
      let w = params["w"] as! Int
      let h = params["h"] as! Int
      guard w >= 256, h >= 256, w % 2 == 0, h % 2 == 0 else { throw TileError.invalidInput }
      if lab?.w != w || lab?.h != h {
        lab = try AppleTiles(width: w, height: h, source: params["shader"] as! String)
      }
      let l = lab!
      let bytes = (params["input"] as! FlutterStandardTypedData).data
      try l.upload(bytes)
      return [
        "device": l.gpu.name, "apple9": l.gpu.supportsFamily(.apple9),
        "simd": l.kernels["gather"]!.threadExecutionWidth, "tileSize": 32,
        "methods": Self.methods,
      ] as [String: Any]
    }
    guard let l = lab else { throw TileError.invalidInput }
    switch method {
    case "image":
      guard let m = params["method"] as? String, Self.methods.contains(m) else {
        throw TileError.invalidInput
      }
      _ = try l.draw(m, .zero)
      return FlutterStandardTypedData(bytes: l.pixels(l.output))
    case "grid":
      guard let m = params["method"] as? String, Self.methods.contains(m) else {
        throw TileError.invalidInput
      }
      _ = try l.draw(m, SIMD2(17, 3), full: false)
      return FlutterStandardTypedData(bytes: l.pixels(l.grid))
    case "measure":
      let orders = params["orders"] as! [[String]]
      let batch = params["batch"] as! Int
      let full = params["full"] as! Bool
      var rows = [[String: Double]]()
      for (i, order) in orders.enumerated() {
        guard Set(order) == Set(Self.methods) else { throw TileError.invalidInput }
        let shift = SIMD2(UInt32((7 * i) % (l.w / 2)), UInt32((3 * i) % l.h))
        var row = [String: Double]()
        for m in order {
          row[m] = try autoreleasepool { try l.draw(m, shift, full: full, batch: batch) }
        }
        rows.append(row)
      }
      return rows
    case "motion":
      let vertical = params["vertical"] as! Bool
      return try Self.methods.map { m -> [String: Any] in
        var prev = [UInt8]()
        var steps = [[Int]]()
        var lows = [[Int]]()
        var highs = [[Int]]()
        for t in 0..<32 {
          try autoreleasepool {
            let dx = vertical ? 0 : t
            let dy = vertical ? t : 0
            _ = try l.draw(m, SIMD2(UInt32(dx), UInt32(dy)))
            let data = l.pixels(l.output)
            var now = [UInt8]()
            var step = [0, 0, 0]
            var low = [255, 255, 255]
            var high = [0, 0, 0]
            data.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
              for y in stride(from: 224, to: l.h - 224, by: 8) {
                for x in stride(from: 224, to: l.w - 224, by: 8) {
                  let offset = 4 * ((y - dy) * l.w + x - dx)
                  for k in 0..<3 {
                    let v = p[offset + k]
                    if t > 0 { step[k] = max(step[k], abs(Int(v) - Int(prev[now.count]))) }
                    low[k] = min(low[k], Int(v))
                    high[k] = max(high[k], Int(v))
                    now.append(v)
                  }
                }
              }
            }
            prev = now
            steps.append(step)
            lows.append(low)
            highs.append(high)
          }
        }
        return ["method": m, "steps": steps, "low": lows, "high": highs, "n": prev.count / 3]
      }
    default: throw TileError.invalidInput
    }
  }
}
