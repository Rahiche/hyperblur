// Pure SwiftUI and Core Image, independent of the Flutter engine.
import Foundation
import SwiftUI
import CoreImage
import ImageIO
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class Replay {
    let base: URL
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    lazy var context = CIContext(options: [.workingColorSpace: space, .cacheIntermediates: false])
    var rows = [[String: Any]]()
    init(_ url: URL) { base = url }

    func run() async throws -> Data {
        for w in [1920, 3840] {
            let h = w*9/16
            var radius = [64.0, 64.0]
            var calibration = [[[Double]]](repeating: [], count: 2)
            var pixels = [UInt8](repeating: 0, count: w*h*4)
            for scene in ["edge", "orbit", "tide", "drift"] {
                func load(_ suffix: String) -> CGImage {
                    let file = base.appendingPathComponent("\(w)-\(scene)\(suffix).png")
                    let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                    let image = CGImageSourceCreateImageAtIndex(
                        CGImageSourceCreateWithURL(file as CFURL, nil)!, 0, options)!
                    precondition(image.width == w && image.height == h)
                    return image
                }
                let image = load(""), mask = load("-mask")
                let source = CIImage(cgImage: image), alpha = CIImage(cgImage: mask)
                let bounds = CGRect(x: 0, y: 0, width: w, height: h)
                let size = CGFloat(w), height = CGFloat(h)
                func draw(_ mode: Int, _ r: CGFloat) -> Int {
                    pixels.withUnsafeMutableBytes { p in
                        autoreleasepool {
                            let t = DispatchTime.now().uptimeNanoseconds
                            if mode == 0 {
                                let original = Image(decorative: image, scale: 1)
                                let view = ZStack {
                                    original
                                    original.blur(radius: r, opaque: true)
                                        .mask(Image(decorative: mask, scale: 1))
                                }.frame(width: size, height: height).clipped()
                                let renderer = ImageRenderer(content: view)
                                renderer.scale = 1
                                renderer.isOpaque = true
                                let cg = renderer.cgImage!
                                precondition(cg.width == w && cg.height == h)
                                let dst = CGContext(data: p.baseAddress, width: w, height: h,
                                    bitsPerComponent: 8, bytesPerRow: w*4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                                dst.setBlendMode(.copy)
                                dst.draw(cg, in: bounds)
                            } else {
                                let blurred = source.clampedToExtent().applyingGaussianBlur(sigma: r)
                                    .cropped(to: bounds)
                                let result = blurred.applyingFilter("CIBlendWithAlphaMask", parameters: [
                                    kCIInputMaskImageKey: alpha, kCIInputBackgroundImageKey: source])
                                context.render(result, toBitmap: p.baseAddress!, rowBytes: w*4,
                                    bounds: bounds, format: .RGBA8, colorSpace: space)
                            }
                            return Int((DispatchTime.now().uptimeNanoseconds - t)/1000)
                        }
                    }
                }
                if scene == "edge" {
                    for m in 0...1 {
                        var test = 64.0, best = Double.infinity
                        for _ in 0..<4 {
                            _ = draw(m, test)
                            let width = Double((-256...256).filter {
                                (26...229).contains(Int(pixels[(w*h/2+w/2+$0)*4]))
                            }.count)
                            calibration[m].append([test, width])
                            precondition(width > 1 && width < 510, "Edge has no visible blur")
                            if abs(width-162) < best {
                                best = abs(width-162)
                                radius[m] = test
                            }
                            if best <= 4 { break }
                            test = min(192, max(8, test*162/width))
                            await Task.yield()
                        }
                    }
                }
                var timings = [[Int]](repeating: [], count: 2)
                for i in -2..<10 {
                    for m in (i.isMultiple(of: 2) ? [0,1] : [1,0]) {
                        let us = draw(m, radius[m])
                        if i >= 0 { timings[m].append(us) }
                        if i == 9 {
                            var red = [Int]()
                            if scene == "edge" {
                                for x in stride(from: -256, through: 256, by: 2) {
                                    red.append(Int(pixels[(w*h/2+w/2+x)*4]))
                                }
                            } else {
                                for y in 0..<18 {
                                    let top = (2*y+1)*h/36
                                    let row = top*w
                                    for x in 0..<32 {
                                        red.append(Int(pixels[(row+(2*x+1)*w/64)*4]))
                                    }
                                }
                            }
                            var result: [String: Any] = ["width": w, "scene": scene,
                                "method": m == 0 ? "SwiftUI" : "CoreImage", "us": timings[m],
                                "radius": radius[m], "red": red]
                            if scene == "edge" { result["calibration"] = calibration[m] }
                            rows.append(result)
                        }
                        // Let UIKit handle its own run loop between synchronous renders.
                        try await Task.sleep(nanoseconds: 1_000_000)
                    }
                }
            }
        }
        return try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
    }
}

#if os(macOS)
@main struct Desktop {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let data = try await Replay(URL(fileURLWithPath: CommandLine.arguments[1])).run()
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .atomic)
    }
}
#else
@main class Delegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    var started = false
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options:
                     [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = UIViewController()
        window?.makeKeyAndVisible()
        #if targetEnvironment(simulator)
        DispatchQueue.main.async {
            _ = self.application(application, open: URL(string:"firebase-game-loop://?scenario=1")!)
        }
        #endif
        return true
    }
    func application(_ application: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        guard url.scheme == "firebase-game-loop", !started else { return false }
        started = true
        Task { @MainActor in
            do {
                let data = try await Replay(Bundle.main.bundleURL.appendingPathComponent("fixtures")).run()
                let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("GameLoopResults")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: dir.appendingPathComponent("native.json"), options: .atomic)
                #if !targetEnvironment(simulator)
                _ = await application.open(URL(string: "firebase-game-loop-complete://")!)
                #endif
            } catch { NSLog("Replay failed %@", String(describing: error)) }
        }
        return true
    }
}
#endif
