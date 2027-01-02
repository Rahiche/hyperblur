import CoreImage
import Foundation
import ImageIO
import MetalPerformanceShaders
import UniformTypeIdentifiers

enum Failure: Error { case noMetal, texture, command, image, invalidTime, edge, invalidArgument }
typealias Operation = (MTLCommandBuffer, MTLTexture, MTLTexture) throws -> Void

enum Method: String, CaseIterable {
  case hyper = "HyperBlur"
  case mps = "MPS"
  case ci = "CI"
  case ciHalf = "CIHalf"
  case box = "Box"
  case tent = "Tent"
  case area = "Area"
  case short = "Short"
  case direct = "Direct"
  case precise = "Precise"
  case linear = "Linear"
  static let main: [Method] = [.hyper, .mps, .ci]
  static let trials: [Method] = [.hyper, .area, .short, .direct, .precise, .linear, .mps]
  var title: String {
    switch self {
    case .mps: return "MPS Gaussian"
    case .ci: return "Core Image"
    case .ciHalf: return "Core Image 16F"
    case .box: return "MPS Box"
    case .tent: return "MPS Tent"
    default: return rawValue
    }
  }
}

struct Size: Hashable {
  let w, h: Int
  init(_ w: Int, _ h: Int) {
    self.w = w
    self.h = h
  }
  var rect: CGRect { CGRect(x: 0, y: 0, width: w, height: h) }
  var region: MTLRegion { MTLRegionMake2D(0, 0, w, h) }
  var name: String { "\(w)×\(h)" }
  static let hd = Size(1920, 1080), uhd = Size(3840, 2160)
}

final class GPU {
  let device: MTLDevice
  let queue: MTLCommandQueue
  let engine: HyperBlur
  let ci, ciHalf: CIContext
  init() throws {
    guard let dev = MTLCreateSystemDefaultDevice(), MPSSupportsMTLDevice(dev),
      let q = dev.makeCommandQueue()
    else { throw Failure.noMetal }
    device = dev
    queue = q
    engine = try HyperBlur(device: dev, library: dev.makeDefaultLibrary(bundle: .main))
    func context(_ format: CIFormat) -> CIContext {
      CIContext(
        mtlCommandQueue: q,
        options: [
          .cacheIntermediates: false, .useSoftwareRenderer: false,
          .workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .workingFormat: format,
        ])
    }
    ci = context(.RGBA8)
    ciHalf = context(.RGBAh)
  }

  func operation(_ method: Method, _ s: Size, _ strength: Float) throws -> Operation {
    switch method {
    case .mps, .box, .tent:
      let filter: MPSUnaryImageKernel
      let width = Int(strength) | 1
      if method == .mps {
        filter = MPSImageGaussianBlur(device: device, sigma: strength)
      } else if method == .box {
        filter = MPSImageBox(device: device, kernelWidth: width, kernelHeight: width)
      } else {
        filter = MPSImageTent(device: device, kernelWidth: width, kernelHeight: width)
      }
      filter.edgeMode = .clamp
      return { filter.encode(commandBuffer: $0, sourceTexture: $1, destinationTexture: $2) }
    case .ci, .ciHalf:
      let ctx = method == .ci ? ci : ciHalf
      return { command, src, dst in
        guard let image = CIImage(mtlTexture: src, options: [.colorSpace: NSNull()]) else {
          throw Failure.image
        }
        let result = image.clampedToExtent().applyingFilter(
          "CIGaussianBlur",
          parameters: [kCIInputRadiusKey: strength]
        ).cropped(to: s.rect)
        ctx.render(result, to: dst, commandBuffer: command, bounds: s.rect, colorSpace: rgb)
      }
    default:
      let plan: HyperBlur.Plan
      if method == .hyper {
        plan = try engine.plan(width: s.w, height: s.h, strength: strength)
      } else {
        let v: [Method: HyperBlur.Variant] = [
          .area: .area, .short: .short, .direct: .direct,
          .precise: .precise, .linear: .linear,
        ]
        plan = try HyperBlur.Plan(engine, s.w, s.h, strength, variant: v[method]!)
      }
      return { try plan.encode($0, from: $1, to: $2) }
    }
  }

  func texture(_ s: Size, shared: Bool = false) throws -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: s.w, height: s.h, mipmapped: false)
    d.storageMode = shared ? .shared : .private
    d.usage = [.shaderRead, .shaderWrite, .renderTarget]
    guard let t = device.makeTexture(descriptor: d) else { throw Failure.texture }
    return t
  }

  func submit(_ body: (MTLCommandBuffer) throws -> Void) throws -> MTLCommandBuffer {
    guard let c = queue.makeCommandBuffer() else { throw Failure.command }
    try body(c)
    c.commit()
    return c
  }

  @discardableResult
  func finish(_ c: MTLCommandBuffer) throws -> Double {
    c.waitUntilCompleted()
    if let e = c.error { throw e }
    guard c.status == .completed, c.gpuStartTime > 0, c.gpuEndTime > c.gpuStartTime else {
      throw Failure.invalidTime
    }
    return (c.gpuEndTime - c.gpuStartTime) * 1000
  }

  func copy(_ src: MTLTexture, _ dst: MTLTexture) throws {
    try finish(
      submit { c in
        guard let b = c.makeBlitCommandEncoder() else { throw Failure.command }
        b.copy(from: src, to: dst)
        b.endEncoding()
      })
  }
  func upload(_ s: Size, _ pixels: [UInt32]) throws -> MTLTexture {
    precondition(pixels.count == s.w * s.h)
    let src = try texture(s, shared: true)
    let dst = try texture(s)
    pixels.withUnsafeBytes {
      src.replace(
        region: s.region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 4 * s.w)
    }
    try copy(src, dst)
    return dst
  }
  func pixels(_ src: MTLTexture) throws -> [UInt32] {
    let s = Size(src.width, src.height)
    let tmp = try texture(s, shared: true)
    try copy(src, tmp)
    var bytes = [UInt32](repeating: 0, count: s.w * s.h)
    bytes.withUnsafeMutableBytes {
      tmp.getBytes($0.baseAddress!, bytesPerRow: 4 * s.w, from: s.region, mipmapLevel: 0)
    }
    return bytes
  }
  func run(_ op: Operation, _ src: MTLTexture, _ dst: MTLTexture) throws -> [UInt32] {
    try finish(submit { try op($0, src, dst) })
    return try pixels(dst)
  }
}

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let bgra = CGBitmapInfo.byteOrder32Little.union(
  CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))

func bitmap(_ s: Size, draw: (CGContext) throws -> Void) throws -> [UInt32] {
  var a = [UInt32](repeating: 0, count: s.w * s.h)
  try a.withUnsafeMutableBytes { p in
    guard
      let ctx = CGContext(
        data: p.baseAddress, width: s.w, height: s.h, bitsPerComponent: 8,
        bytesPerRow: s.w * 4, space: rgb, bitmapInfo: bgra.rawValue)
    else { throw Failure.image }
    try draw(ctx)
  }
  return a
}

func makeImage(_ s: Size, _ a: [UInt32]) throws -> CGImage {
  let data = a.withUnsafeBytes { Data($0) }
  guard let provider = CGDataProvider(data: data as CFData),
    let image = CGImage(
      width: s.w, height: s.h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * s.w,
      space: rgb, bitmapInfo: bgra, provider: provider, decode: nil, shouldInterpolate: true,
      intent: .defaultIntent)
  else { throw Failure.image }
  return image
}

func savePNG(_ image: CGImage, _ url: URL) throws {
  guard
    let dst = CGImageDestinationCreateWithURL(
      url as CFURL, UTType.png.identifier as CFString, 1, nil)
  else { throw Failure.image }
  CGImageDestinationAddImage(dst, image, nil)
  if !CGImageDestinationFinalize(dst) { throw Failure.image }
}

func photo(_ url: URL, _ s: Size, shift: Double = 0) throws -> [UInt32] {
  let options: [CFString: Any] = [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceCreateThumbnailWithTransform: true,
    kCGImageSourceThumbnailMaxPixelSize: max(s.w, s.h) * 2,
  ]
  guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
    let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
  else { throw Failure.image }
  return try bitmap(s) { ctx in
    ctx.setFillColor(gray: 0.1, alpha: 1)
    ctx.fill(s.rect)
    let scale = max(Double(s.w + 32) / Double(image.width), Double(s.h) / Double(image.height))
    let w = Double(image.width) * scale
    let h = Double(image.height) * scale
    ctx.interpolationQuality = .high
    ctx.draw(
      image,
      in: CGRect(x: (Double(s.w) - w) / 2 + shift, y: (Double(s.h) - h) / 2, width: w, height: h))
  }
}

func sampleURL(_ name: String) -> URL {
  Bundle.main.url(forResource: name, withExtension: "jpg")!
}
