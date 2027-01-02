import CoreGraphics
import CoreText
import Foundation
import Metal

enum Control {
  case apple, hyper, play, open, count, strength, compare, film, previous, speed, hz30, hz60, hz120
}
struct DisplayState {
  var mode: Mode
  var film: Film?
  var count: Int
  var strength: Int
  var playing: Bool
  var resolution: String
  var message: String?
  var isTrack: Bool
  var rate: Int
  var maximum: Int
  var cadence: Cadence
  var speed: Double
}

struct Instruments {
  private let dark = CGColor(red: 0.025, green: 0.034, blue: 0.085, alpha: 0.91)
  private let mint = CGColor(red: 0.38, green: 1, blue: 0.87, alpha: 1)
  private let peach = CGColor(red: 1, green: 0.73, blue: 0.44, alpha: 1)
  private let white = CGColor(gray: 1, alpha: 1)
  private let dim = CGColor(red: 0.77, green: 0.8, blue: 0.92, alpha: 1)
  private let size: CGSize
  private let small: Bool
  private let bar: CGRect
  private let info: CGRect
  private let film: CGRect
  private let controls: CGRect
  private let compare: CGRect
  private let result: CGRect
  private let pace: CGRect
  private let buttons: [(Control, CGRect)]

  init(size: CGSize) {
    self.size = size
    let narrow = size.width < 640
    let margin: CGFloat = size.width < 960 ? 10 : 22
    small = size.width < 880
    let w = size.width
    let h = size.height
    let available = w - 2 * margin
    let box = CGRect(
      x: margin, y: margin, width: narrow ? available : min(300, available * 0.282), height: 56)
    bar = box
    let stats = narrow ? available : min(402, available * 0.38)
    info = CGRect(
      x: narrow ? margin : w - margin - stats, y: narrow ? box.maxY + 7 : margin,
      width: stats, height: 56)
    let space = info.minX - box.maxX
    let titleWidth = min(available, narrow ? 345 : min(316, space - 16))
    let x = narrow ? w * 0.5 : box.maxX + space * 0.5
    film = CGRect(
      x: x - titleWidth * 0.5, y: narrow ? info.maxY + 7 : margin,
      width: titleWidth, height: narrow ? 48 : 56)
    let base = CGRect(
      x: margin, y: h - margin - 52, width: narrow ? available : min(385, available * 0.48),
      height: 52)
    controls = base
    let ab = CGRect(
      x: narrow ? w - margin - 112 : w - margin - (small ? 114 : 146),
      y: narrow ? base.minY - 58 : base.minY,
      width: narrow ? 112 : (small ? 114 : 146), height: narrow ? 50 : 52)
    compare = ab
    let rx = narrow ? margin : base.maxX + 7
    pace = CGRect(x: rx, y: ab.minY, width: ab.minX - rx - 7, height: ab.height)
    let rw = min(available, 380)
    result = CGRect(x: (w - rw) / 2, y: ab.minY - 57, width: rw, height: 50)
    var items: [(Control, CGRect)] = [
      (.apple, CGRect(x: box.minX, y: box.minY, width: box.width / 2, height: 56)),
      (.hyper, CGRect(x: box.midX, y: box.minY, width: box.width / 2, height: 56)),
      (.compare, ab),
    ]
    let part = (base.width - 50) / 3
    items.append((.play, CGRect(x: base.minX, y: base.minY, width: 50, height: 52)))
    for (i, action) in [Control.open, .count, .strength].enumerated() {
      items.append(
        (
          action,
          CGRect(x: base.minX + 50 + CGFloat(i) * part, y: base.minY, width: part, height: 52)
        ))
    }
    items.append((.film, film))
    let sw = min(88, pace.width * 0.24)
    let step = min(65, (pace.width - sw) / 3)
    for (i, control) in [Control.hz30, .hz60, .hz120].enumerated() {
      items.append(
        (
          control,
          CGRect(x: pace.minX + step * CGFloat(i), y: pace.minY, width: step, height: pace.height)
        ))
    }
    items.append((.speed, CGRect(x: pace.maxX - sw, y: pace.minY, width: sw, height: pace.height)))
    buttons = items
  }

  func hit(_ p: CGPoint) -> Control? {
    if film.contains(p) && p.x < film.minX + 37 { return .previous }
    return buttons.first { $0.1.contains(p) }?.0
  }

  /// Static between instrument updates. The movie recorder receives the
  /// very same composited pixels that the user sees in the Metal view.
  func draw(_ device: MTLDevice, _ output: CGSize, _ state: DisplayState, _ meter: MeterSnapshot)
    -> MTLTexture?
  {
    let w = Int(output.width)
    let h = Int(output.height)
    guard
      let c = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    c.translateBy(x: 0, y: output.height)
    c.scaleBy(x: output.width / size.width, y: -output.height / size.height)

    func panel(_ rect: CGRect, _ fill: CGColor, _ radius: CGFloat = 17, _ border: Bool = true) {
      let path = CGPath(
        roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
      c.addPath(path)
      c.setFillColor(fill)
      c.fillPath()
      if border {
        c.addPath(path)
        c.setStrokeColor(CGColor(gray: 1, alpha: 0.25))
        c.setLineWidth(0.9)
        c.strokePath()
      }
    }
    func label(
      _ s: String, _ x: CGFloat, _ y: CGFloat, _ pt: CGFloat, _ color: CGColor,
      _ limit: CGFloat = 1000, _ bold: Bool = true
    ) {
      let font = CTFontCreateWithName(
        (bold ? "HelveticaNeue-Bold" : "HelveticaNeue-Medium") as CFString, pt, nil)
      let attr = [
        NSAttributedString.Key(kCTFontAttributeName as String): font as Any,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color as Any,
      ]
      let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attr))
      let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
      let scale = min(1, limit / max(1, width))
      c.saveGState()
      c.translateBy(x: x - width * scale / 2, y: y + CTFontGetCapHeight(font) * scale / 2)
      c.scaleBy(x: scale, y: -scale)
      c.textMatrix = .identity
      c.textPosition = .zero
      CTLineDraw(line, c)
      c.restoreGState()
    }
    let active = state.mode == .hyper ? mint : peach
    panel(bar, dark)
    for (i, mode) in [Mode.mps, .hyper].enumerated() {
      let rect = buttons[i].1.insetBy(dx: 5, dy: 5)
      let selected = mode == state.mode && !meter.testing
      if selected { panel(rect, active, 13, false) }
      label(mode.title, rect.midX, rect.midY, 18, selected ? dark : white, rect.width - 8)
    }
    panel(film, dark)
    let caption =
      state.isTrack ? "Metal  ·  \(state.resolution)" : state.film?.credit ?? state.resolution
    let title = state.isTrack ? "Light Run" : state.film?.title ?? "Your video"
    label(title, film.midX, film.midY - 9, 17, white, film.width - 55)
    label(caption, film.midX, film.midY + 11, 11, dim, film.width - 18, false)
    c.setLineWidth(2.2)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.setStrokeColor(mint)
    for side: CGFloat in [-1, 1] {
      let x = film.midX + side * (film.width / 2 - 15)
      c.move(to: CGPoint(x: x - 5 * side, y: film.midY - 14))
      c.addLine(to: CGPoint(x: x, y: film.midY - 9))
      c.addLine(to: CGPoint(x: x - 5 * side, y: film.midY - 4))
      c.strokePath()
    }
    panel(info, dark)
    let column = info.width / 3
    let apple = meter.liveTime(.mps)
    let hyper = meter.liveTime(.hyper)
    #if targetEnvironment(simulator)
      let current = "Simulator"
    #else
      let current = meter.liveTime(state.mode).map { String(format: "%.2f ms", $0) } ?? "—"
    #endif
    let shown = state.cadence.fps
    let titles =
      meter.testing
      ? ["MPS  ·  ms", "HYPER  ·  ms", "PAIRS"]
      : [state.playing ? "BLUR GPU" : "LAST BLUR", "DISPLAY", shown == nil ? "RENDER" : "P95 GAP"]
    let data: [String]
    if meter.testing {
      let matches = min(60, max(0, meter.submitted / 2 - Meter.warmup))
      let a = apple.map { String(format: "%.2f", $0) } ?? "—"
      let b = hyper.map { String(format: "%.2f", $0) } ?? "—"
      data = [a, b, "\(matches) / 60"]
    } else {
      let displayed = shown.map { "\($0) fps" } ?? "—"
      let fallback = meter.fps.map { "\($0) fps" } ?? "—"
      let gap = state.cadence.p95.map { String(format: "%.1f ms", $0) } ?? fallback
      data = [current, displayed, gap]
    }
    for i in 0...2 {
      let x = info.minX + (CGFloat(i) + 0.5) * column
      if i > 0 {
        c.setFillColor(CGColor(gray: 1, alpha: 0.2))
        c.fill(CGRect(x: x - column * 0.5, y: info.minY + 12, width: 1, height: 32))
      }
      label(titles[i], x, info.minY + 15, 10.5, dim, column - 7)
      label(
        data[i], x, info.minY + 37, i == 2 ? 17 : 20,
        i == 0 ? (meter.testing ? peach : active) : (meter.testing && i == 1 ? mint : white),
        column - 10)
    }
    panel(controls, dark)
    let play = buttons[3].1
    c.setFillColor(white)
    if state.playing {
      for dx in [-5.0, 2.0] {
        c.fill(CGRect(x: play.midX + dx, y: play.midY - 7, width: 3.5, height: 14))
      }
    } else {
      c.move(to: CGPoint(x: play.midX - 5, y: play.midY - 8))
      c.addLine(to: CGPoint(x: play.midX + 8, y: play.midY))
      c.addLine(to: CGPoint(x: play.midX - 5, y: play.midY + 8))
      c.closePath()
      c.fillPath()
    }
    for (i, text) in ["Open video", "\(state.count) bubbles", "\(state.strength) px"].enumerated() {
      let rect = buttons[4 + i].1
      c.setFillColor(CGColor(gray: 1, alpha: 0.22))
      c.fill(CGRect(x: rect.minX, y: rect.minY + 13, width: 1, height: 26))
      label(text, rect.midX, rect.midY, small ? 14 : 15, white, rect.width - 10)
    }
    panel(pace, dark)
    for (i, hz) in [30, 60, 120].enumerated() {
      let box = buttons[8 + i].1.insetBy(dx: 3.5, dy: 4.5)
      let selected = hz == state.rate
      if selected { panel(box, mint, 12, false) }
      label("\(hz)", box.midX, box.midY - 6, 17, selected ? dark : white, box.width - 3)
      label(
        selected ? "TARGET" : "FPS", box.midX, box.midY + 10, 9, selected ? dark : dim,
        box.width - 4)
    }
    let speed = buttons[11].1
    c.setFillColor(CGColor(gray: 1, alpha: 0.22))
    c.fill(CGRect(x: speed.minX, y: speed.minY + 12, width: 1, height: 26))
    label(
      state.speed == 0.5 ? "½×" : "\(Int(state.speed))×", speed.midX, speed.midY - 6, 17, mint,
      speed.width - 4)
    label("SPEED", speed.midX, speed.midY + 10, 9, dim, speed.width - 6)
    let left = buttons[10].1.maxX + 6
    let right = speed.minX - 6
    let ceiling = state.maximum > 0 && state.rate > state.maximum
    if right - left > 72 {
      let mid = (right + left) * 0.5
      let labelText = state.maximum > 0 ? "\(state.maximum) Hz max" : "Frame time"
      label(labelText, mid, pace.midY - 9, 12, ceiling ? peach : dim, right - left - 2)
      let gaps = state.cadence.history
      let budget = 1000 / Double(min(state.rate, max(1, state.maximum)))
      let dx = (right - left) / 56
      for (i, gap) in gaps.enumerated() {
        let height = min(16, max(1, 9 * gap / budget))
        c.setFillColor(gap > budget * 1.45 ? peach : mint)
        c.fill(
          CGRect(
            x: right - dx * CGFloat(gaps.count - i), y: pace.midY + 16 - height,
            width: max(1, dx - 1), height: height))
      }
    }
    panel(compare, dark)
    label(
      meter.testing ? "Stop A/B" : "Compare A/B", compare.midX, compare.midY, 16, mint,
      compare.width - 16)
    if let message = state.message {
      panel(result, dark)
      label(message, result.midX, result.midY, 15, white, result.width - 16)
    } else if meter.testing {
      panel(result, dark)
      label("Matching frames", result.midX, result.midY - 5, 15, white, result.width - 10)
      let line = CGRect(
        x: result.minX + 18, y: result.maxY - 14, width: result.width - 36, height: 4)
      panel(line, CGColor(gray: 1, alpha: 0.18), 2, false)
      panel(
        CGRect(x: line.minX, y: line.minY, width: line.width * meter.progress, height: 4), mint, 2,
        false)
    } else if let r = meter.result {
      let gain = 100 * (1 - r.hyper / r.apple)
      let title = String(
        format: "HyperBlur %.1f%% %@ GPU time", abs(gain), gain >= 0 ? "less" : "more")
      panel(result, dark)
      label(title, result.midX, result.midY - 9, 16, gain >= 0 ? mint : peach, result.width - 16)
      label(
        String(format: "Last A/B   ·   %.2f vs %.2f ms", r.hyper, r.apple), result.midX,
        result.midY + 10, 12, dim, result.width - 16)
    } else if ceiling && right - left <= 72 {
      let small = CGRect(x: result.midX - 77, y: result.maxY - 31, width: 154, height: 30)
      panel(small, dark, 14)
      label("Screen limit  ·  \(state.maximum) Hz", small.midX, small.midY, 12, peach, 144)
    }
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    d.storageMode = .shared
    d.usage = .shaderRead
    guard let t = device.makeTexture(descriptor: d), let bytes = c.data else { return nil }
    t.replace(
      region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
    return t
  }
}
