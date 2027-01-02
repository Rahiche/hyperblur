import AppKit

// The icon is vector artwork rendered at each macOS icon size at build time.
func icons(_ url: URL) throws {
  for n in [16, 32, 128, 256, 512] {
    for factor in 1...2 {
      let px = n * factor
      let s = Size(px, px)
      let art = try bitmap(s) { c in
        c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
        let box = CGRect(x: 88, y: 88, width: 848, height: 848)
        let edge = CGPath(roundedRect: box, cornerWidth: 196, cornerHeight: 196, transform: nil)
        c.setShadow(
          offset: CGSize(width: 0, height: -18), blur: 43, color: CGColor(gray: 0, alpha: 0.4))
        c.addPath(edge)
        c.fillPath()
        c.setShadow(offset: .zero, blur: 0, color: nil)
        c.addPath(edge)
        c.clip()
        let grad = CGGradient(
          colorsSpace: rgb,
          colors: [
            CGColor(red: 0.08, green: 0.07, blue: 0.23, alpha: 1),
            CGColor(red: 0.31, green: 0.19, blue: 0.80, alpha: 1),
          ] as CFArray, locations: nil)!
        c.drawLinearGradient(
          grad, start: CGPoint(x: 160, y: 90), end: CGPoint(x: 900, y: 940),
          options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.setBlendMode(.screen)
        for i in 0..<3 {
          let t = CGFloat(i)
          let color = CGColor(red: 0.35 + 0.32 * t, green: 0.88 - 0.25 * t, blue: 1, alpha: 0.85)
          c.setShadow(offset: .zero, blur: 72, color: color)
          c.setFillColor(color)
          c.fillEllipse(in: CGRect(x: 195 + 150 * t, y: 242 + 103 * t, width: 337, height: 337))
        }
        c.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
        c.setLineWidth(9)
        c.addPath(edge)
        c.strokePath()
      }
      try savePNG(
        makeImage(s, art), url.appendingPathComponent("icon_\(n)x\(n)\(factor==1 ? "" : "@2x").png")
      )
    }
  }
}

func preview(_ g: GPU, _ url: URL) throws {
  let s = Size.hd
  let output = try g.texture(s)
  let scenes: [Scene] = [.tokyo, .alpine, .lights, .test]
  let strengths = [16, 32, 64, 16]
  let canvas = Size(2180, 1570)
  let pixels = try bitmap(canvas) { c in
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    defer { NSGraphicsContext.restoreGraphicsState() }
    c.setFillColor(red: 0.074, green: 0.077, blue: 0.097, alpha: 1)
    c.fill(canvas.rect)
    let purple = NSColor(srgbRed: 0.67, green: 0.63, blue: 1, alpha: 1)
    func label(
      _ text: String, _ x: Int, _ y: Int, _ font: CGFloat, _ color: NSColor = .white,
      _ weight: NSFont.Weight = .medium
    ) {
      (text as NSString).draw(
        at: CGPoint(x: x, y: canvas.h - y - Int(font * 1.24)),
        withAttributes: [
          .font: NSFont.systemFont(ofSize: font, weight: weight), .foregroundColor: color,
        ])
    }
    label("HyperBlur", 42, 31, 46, purple, .bold)
    label("Metal comparison", 305, 34, 42, .white, .semibold)
    label("1920 × 1080   /   BGRA8   /   Clamp", 1650, 49, 26, .lightGray)
    for (j, title) in ["Original", "HyperBlur", "MPS Gaussian", "Core Image"].enumerated() {
      label(title, 42 + 528 * j, 121, 26, j == 1 ? purple : .white, .semibold)
    }
    for (i, scene) in scenes.enumerated() {
      try autoreleasepool {
        let values = try scene.pixels(s)
        let src = try g.upload(s, values)
        let matches = try calibrate(g, s, Float(strengths[i]), Method.main)
        let y = 170 + i * 345
        for j in 0..<4 {
          let data = j == 0 ? values : try g.run(matches[j - 1].operation, src, output)
          let rect = CGRect(x: 42 + 528 * j, y: canvas.h - y - 288, width: 512, height: 288)
          c.saveGState()
          c.addPath(CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil))
          c.clip()
          c.interpolationQuality = .high
          c.draw(try makeImage(s, data), in: rect)
          c.restoreGState()
          let caption =
            j == 0
            ? "\(scene.rawValue)    /    \(strengths[i]) px"
            : "10–90% edge    \(format(matches[j-1].spread,1)) px"
          label(caption, 42 + 528 * j, y + 298, 20, j == 1 ? purple : .lightGray)
        }
      }
    }
  }
  try savePNG(makeImage(canvas, pixels), url)
}
