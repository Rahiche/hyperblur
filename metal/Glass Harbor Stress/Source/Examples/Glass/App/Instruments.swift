import CoreGraphics
import CoreText
import Foundation
import Metal

enum Control { case hyper, apple, minus, plus, compare, preset }

struct DisplayState {
  var apple: Bool
  var levels: Int
  var target: Int
  var stats: Stats
  var status: String?
  var automated: Bool
  var results: [Stats]?
  var bubbles: Int
}

struct Instruments {
  private let dark = CGColor(red: 0.025, green: 0.034, blue: 0.085, alpha: 0.91)
  private let mint = CGColor(red: 0.38, green: 1, blue: 0.87, alpha: 1)
  private let peach = CGColor(red: 1, green: 0.73, blue: 0.44, alpha: 1)
  private let white = CGColor(gray: 1, alpha: 1)
  private let dim = CGColor(red: 0.77, green: 0.8, blue: 0.92, alpha: 1)
  private let size: CGSize
  private let bar, info, levels, meter, compare, result: CGRect
  private let buttons: [(Control, CGRect)]
  private let narrow: Bool
  init(size: CGSize) {
    self.size = size
    let w = size.width
    let h = size.height
    let margin: CGFloat = w < 940 ? 9 : 21
    let width = w - margin * 2
    let step: CGFloat = 8
    let small = width < 650
    narrow = small
    let height: CGFloat = h < 355 ? 42 : 54
    let top = CGRect(
      x: margin, y: margin, width: small ? width : min(326, width * 0.35), height: height)
    bar = top
    let right = small ? width : min(478, width * 0.54)
    info = CGRect(
      x: w - margin - right, y: small ? top.maxY + step : margin, width: right, height: height)
    let base = h - margin - height
    let bw = small ? width * 0.34 : min(width * 0.18, 180)
    let stack = CGRect(
      x: margin, y: base, width: small ? width - bw - step : top.width, height: height)
    levels = stack
    let action = CGRect(x: w - margin - bw, y: base, width: bw, height: height)
    compare = action
    let left = small ? margin : stack.maxX + step
    let my = small ? base - height - step : base
    meter = CGRect(x: left, y: my, width: small ? width : action.minX - step - left, height: height)
    let rw = min(455, width)
    result = CGRect(x: (w - rw) / 2, y: my - height - step, width: rw, height: height)
    buttons = [
      (.hyper, CGRect(x: top.minX, y: top.minY, width: top.width / 2, height: top.height)),
      (.apple, CGRect(x: top.midX, y: top.minY, width: top.width / 2, height: top.height)),
      (.minus, CGRect(x: stack.minX, y: base, width: height, height: height)),
      (.plus, CGRect(x: stack.maxX - height, y: base, width: height, height: height)),
      (.compare, action),
      (.preset, stack),
    ]
  }

  func hit(_ p: CGPoint) -> Control? {
    buttons.first { $0.1.contains(p) }?.0
  }

  func draw(_ device: MTLDevice, _ output: CGSize, _ state: DisplayState) -> MTLTexture? {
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
    let active = state.apple ? peach : mint
    let compact = bar.height < 48
    let sub = compact ? CGFloat(10) : 12
    let main = compact ? CGFloat(17) : 21
    let tint = CGColor(red: 0.13, green: 0.16, blue: 0.23, alpha: 1)
    panel(bar, dark)
    for i in 0...1 {
      let box = buttons[i].1.insetBy(dx: 5, dy: 5)
      let selected = state.apple == (i == 1)
      if selected { panel(box, active, 13, false) }
      label(
        i == 1 ? "Apple MPS" : "HyperBlur", box.midX, box.midY, 18, selected ? dark : white,
        box.width - 8)
    }
    func columns(_ rect: CGRect, _ cells: [(String, String, CGColor)]) {
      panel(rect, dark)
      let part = (rect.width - 6) / CGFloat(cells.count)
      for (i, cell) in cells.enumerated() {
        let x = rect.minX + 3 + (CGFloat(i) + 0.5) * part
        label(cell.0, x, rect.midY - (compact ? 6 : 8), main, cell.2, part - 4)
        label(cell.1, x, rect.midY + (compact ? 10 : 13), sub, dim, part - 4, false)
      }
    }
    let s = state.stats
    columns(
      info,
      [
        (s.fps, "Displayed FPS", active), (s.misses, "Shortfall · 2s", s.missed > 0 ? peach : white),
        (String(state.target), "Target FPS", white),
      ])
    columns(
      meter,
      [
        (s.percentile(0.5), "P50 · GPU ms", white), (s.percentile(0.95), "P95 · ms", white),
        (s.percentile(1), "Peak · ms", white),
      ])
    panel(levels, dark)
    for i in 2...3 {
      let box = buttons[i].1.insetBy(dx: 5, dy: 5)
      panel(box, tint, 12, false)
      label(i == 2 ? "−" : "+", box.midX, box.midY, 25, white)
    }
    let space = levels.width - levels.height * 2
    label("\(state.levels) focus levels ↻", levels.midX, levels.midY - 8, 18, white, space)
    label(
      "1080p  ·  \(state.bubbles) bubbles", levels.midX, levels.midY + 11, sub, dim, space, false)
    panel(compare, state.status == nil ? mint : peach)
    label(
      state.status == nil ? "Run A/B" : (state.automated ? "Auto A/B" : "Stop"), compare.midX,
      compare.midY, 18, dark, compare.width - 12)
    if let progress = state.status, !narrow || size.height > 300 {
      panel(result, dark)
      label(progress, result.midX, result.midY, 17, active, result.width - 12)
    } else if let summary = state.results {
      panel(result, dark)
      label(
        "Last A/B   ·   HyperBlur \(summary[0].fps)   /   MPS \(summary[1].fps) FPS", result.midX,
        result.midY - 9, 17, white, result.width - 16)
      label(
        "Median GPU   \(summary[0].percentile(0.5))  /  \(summary[1].percentile(0.5)) ms    ·    Shortfall   \(summary[0].misses)  /  \(summary[1].misses)",
        result.midX, result.midY + 11, 13, dim, result.width - 16)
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
