// A folded ribbon built from two offset gradient strokes.
import CoreGraphics
import Foundation
import ImageIO

for n in [76, 152, 167] {
  let rgb = CGColorSpaceCreateDeviceRGB()
  let c = CGContext(
    data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
    space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  c.scaleBy(x: CGFloat(n) / 100, y: CGFloat(n) / 100)
  func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: 1)
  }
  func gradient(_ from: CGColor, _ to: CGColor) {
    let g = CGGradient(colorsSpace: rgb, colors: [from, to] as CFArray, locations: nil)!
    c.drawLinearGradient(
      g, start: CGPoint(x: 20, y: 15), end: CGPoint(x: 80, y: 85),
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
  }
  gradient(color(0.02, 0.04, 0.13), color(0.09, 0.21, 0.31))
  c.setLineCap(.round)
  c.setLineWidth(14)
  for i in 0...1 {
    c.saveGState()
    c.move(to: CGPoint(x: 26, y: 25 + i * 23))
    c.addLine(to: CGPoint(x: 50, y: 49 + i * 23))
    c.addLine(to: CGPoint(x: 74, y: 25 + i * 23))
    c.setLineJoin(.round)
    c.replacePathWithStrokedPath()
    c.clip()
    if i == 0 {
      gradient(color(0.39, 0.32, 1), color(0.1, 0.92, 1))
    } else {
      gradient(color(0.05, 0.73, 0.98), color(0.7, 1, 0.78))
    }
    c.restoreGState()
  }
  let url = URL(fileURLWithPath: CommandLine.arguments[1] + "/Icon\(n).png")
  let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(file, c.makeImage()!, nil)
  precondition(CGImageDestinationFinalize(file))
}
