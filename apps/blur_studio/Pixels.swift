import Cocoa
import ImageIO

private let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
private let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

struct Frame {
    let w: Int
    let h: Int
    var bytes: Data
    var image: CGImage {
        CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4*w,
                space: rgb, bitmapInfo: info, provider: CGDataProvider(data: bytes as CFData)!,
                decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    init(_ w: Int, _ h: Int, draw: ((CGContext) -> Void)? = nil) {
        self.w = w; self.h = h
        bytes = Data(count: w*h*4)
        if let draw {
            bytes.withUnsafeMutableBytes { ptr in
                let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                    bytesPerRow: 4*w, space: rgb, bitmapInfo: info.rawValue)!
                ctx.setFillColor(CGColor(gray: 0.06, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                draw(ctx)
            }
        }
    }

    static func load(_ url: URL, thumbnail: Bool = false, crop: Bool = false) -> Frame? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnail ? 480 : (crop ? 7200 : 3840),
            kCGImageSourceCreateThumbnailWithTransform: true]
        guard var photo = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
        if !thumbnail && crop && photo.width >= 3840 && photo.height >= 2160 {
            let rect = CGRect(x: (photo.width-3840)/2, y: (photo.height-2160)/2, width: 3840, height: 2160)
            guard let cut = photo.cropping(to: rect) else { return nil }
            photo = cut
        }
        guard photo.width >= 2 && photo.height >= 2 else { return nil }
        return Frame(photo.width, photo.height) { ctx in
            ctx.draw(photo, in: CGRect(x: 0, y: 0, width: photo.width, height: photo.height))
        }
    }

    // Shift the original opaque pixels by an integer displacement every frame.
    // Repeat the edge column. Never pan a previously shifted or blurred image.
    func panned(_ time: Double) -> Frame {
        let shift = Int((Double(min(32, w/4)) * sin(time * 0.8)).rounded())
        if shift == 0 { return self }
        let from = max(0, -shift), to = max(0, shift), span = w - abs(shift)
        var frame = Frame(w,h)
        bytes.withUnsafeBytes { src in
            frame.bytes.withUnsafeMutableBytes { dst in
                let input = src.bindMemory(to: UInt32.self)
                let output = dst.bindMemory(to: UInt32.self)
                for y in 0..<h {
                    let i = y*w
                    memcpy(output.baseAddress! + i+to, input.baseAddress! + i+from, span*4)
                    for x in 0..<to { output[i+x] = input[i] }
                    for x in (to+span)..<w { output[i+x] = input[i+w-1] }
                }
            }
        }
        return frame
    }

    // Generate a new input image for each motion frame.
    static func spectrum(_ time: Double, small: Bool = false) -> Frame {
        let w = small ? 320 : 1280, h = w*9/16
        return Frame(w,h) { c in
            c.scaleBy(x: CGFloat(w)/1280, y: CGFloat(w)/1280)
            c.setFillColor(CGColor(srgbRed: 0.026, green: 0.032, blue: 0.12, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
            let palette: [(CGFloat,CGFloat,CGFloat)] = [(0.2,0.12,1),(0.02,0.93,0.93),(1,0.03,0.33),(1,0.5,0.06),(0.53,0.02,1)]
            c.setBlendMode(.screen)
            for i in 0..<22 {
                let j = Double(i)
                let phase = time * (0.5 + 0.06 * Double(i%5)) + j*2.39
                let x = 640 + 560 * cos(phase) + 68 * sin(j*3.4 + time)
                let y = 360 + 280 * sin(phase*1.9 + j*0.53)
                let r = i < 5 ? 174.0 : 16 + 69 * (0.5 + 0.5 * sin(phase))
                let (red,green,blue) = palette[i%5]
                let a = CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
                let b = CGColor(srgbRed: red*0.3, green: green*0.25, blue: blue*0.38, alpha: 1)
                let grad = CGGradient(colorsSpace: rgb, colors: [a,b] as CFArray, locations: [0,1])!
                let box = CGRect(x:x-r,y:y-r,width:2*r,height:2*r)
                c.saveGState()
                c.addEllipse(in: box); c.clip()
                c.drawLinearGradient(grad, start: CGPoint(x:x-r*0.5, y:y+r), end:CGPoint(x:x+r*0.6, y:y-r),
                                     options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
                c.restoreGState()
                c.setStrokeColor(a.copy(alpha:0.65)!)
                c.setLineWidth(2)
                c.strokeEllipse(in:box.insetBy(dx:-14,dy:-14))
            }
        }
    }

    // Move a 32-pixel grating with a phase reversal at the center. Keep
    // both outer edges fixed so clamp changes do not masquerade as flicker.
    static func stripes(_ time: Double, small: Bool = false) -> Frame {
        let w = small ? 320 : 1280, h = w*9/16
        let shift = Int((16 * sin(time * 1.4)).rounded())
        var frame = Frame(w,h)
        frame.bytes.withUnsafeMutableBytes { data in
            let row = data.bindMemory(to: UInt8.self)
            for x in 0..<w {
                let q = x - w/2 - shift
                let bright = ((q & 31) < 16) != (q < 0)
                let value: UInt8 = x < 32 || x >= w-32 ? 128 : (bright ? 255 : 0)
                row[x*4] = value
                row[x*4+1] = value
                row[x*4+2] = value
                row[x*4+3] = 255
            }
            let ptr = data.baseAddress!
            for y in 1..<h { memcpy(ptr.advanced(by:y*w*4), ptr, w*4) }
        }
        return frame
    }

    static func lines(small: Bool) -> Frame {
        let w = small ? 320 : 1920
        return Frame(w,w*9/16) { c in
            c.scaleBy(x: CGFloat(w)/1920, y: CGFloat(w)/1920)
            c.translateBy(x:960,y:540)
            for i in 0..<96 {
                let angle = Double(i)*Double.pi/48
                let fill = i % 3 == 0 ? CGColor(srgbRed:1, green:0.34, blue:0.08, alpha:1) : CGColor(gray: 1,alpha: 1)
                c.setFillColor(fill); c.move(to:.zero)
                c.addArc(center:.zero,radius:1200,startAngle:angle,endAngle:angle+Double.pi/96,clockwise:false)
                c.closePath(); c.fillPath()
            }
            for size in [88,184,303] {
                c.setStrokeColor(CGColor(gray:0.06,alpha:1))
                c.setLineWidth(20)
                c.strokeEllipse(in:CGRect(x:-size,y:-size,width:2*size,height:2*size))
            }
        }
    }

    func render(_ sigma: Int, _ mode: Int, _ passes: Int = 1) -> (Frame, Double, Bool)? {
        var out = Frame(w,h)
        var times = [Double]()
        var redo = false
        let ok = bytes.withUnsafeBytes { a in
            out.bytes.withUnsafeMutableBytes { b -> Bool in
                for _ in 0..<passes {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let status = blur(a.bindMemory(to: UInt8.self).baseAddress, b.bindMemory(to: UInt8.self).baseAddress,
                                      Int32(w), Int32(h), Int32(sigma), Int32(mode))
                    times.append(Double(DispatchTime.now().uptimeNanoseconds - start)/1e6)
                    if status < 0 { return false }
                    redo = status == 1
                }
                return true
            }
        }
        return ok ? (out, times.sorted()[passes/2], redo) : nil
    }

    func difference(_ other: Frame) -> (CGImage, Int, Int) {
        var map = Frame(w,h)
        var peak: Int32 = 0
        let n = bytes.withUnsafeBytes { a in other.bytes.withUnsafeBytes { b in
            map.bytes.withUnsafeMutableBytes { dst in
                compareRGB(a.bindMemory(to: UInt8.self).baseAddress, b.bindMemory(to: UInt8.self).baseAddress,
                           dst.bindMemory(to: UInt8.self).baseAddress, Int32(w), Int32(h), &peak)
            }
        }}
        return (map.image,Int(n),Int(peak))
    }
}

func writePNG(_ image: CGImage, _ url: URL) -> Bool {
    guard let out = CGImageDestinationCreateWithURL(url as CFURL,"public.png" as CFString,1,nil) else { return false }
    CGImageDestinationAddImage(out,image,nil)
    return CGImageDestinationFinalize(out)
}

func makeIcon(_ path: String) {
    try! FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
    for w in [16,32,128,256,512] {
        for scale in [1,2] {
            let n = w*scale
            let icon = Frame(n,n) { c in
                c.clear(CGRect(x:0,y:0,width:n,height:n))
                let s = CGFloat(n)/1024
                c.scaleBy(x:s,y:s)
                c.addPath(CGPath(roundedRect:CGRect(x:65,y:65,width:894,height:894),cornerWidth:202,cornerHeight:202,transform:nil))
                c.clip()
                c.setFillColor(CGColor(srgbRed:0.05,green:0.08,blue:0.112,alpha:1))
                c.fill(CGRect(x:0,y:0,width:1024,height:1024))
                for i in 0..<6 {
                    c.setStrokeColor(CGColor(srgbRed:0.39,green:1,blue:0.82,alpha:0.24+0.15*Double(i)))
                    c.setLineWidth(36)
                    c.strokeEllipse(in:CGRect(x:155+i*53,y:222,width:448,height:580))
                }
            }
            let name = "icon_\(w)x\(w)" + (scale == 1 ? "" : "@2x") + ".png"
            precondition(writePNG(icon.image, URL(fileURLWithPath:path).appendingPathComponent(name)))
        }
    }
}
