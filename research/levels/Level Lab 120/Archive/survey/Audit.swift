import ImageIO
import MetalKit
import UniformTypeIdentifiers

// Choose the positive part of the failed six/12 blend minus the reference.
// This is the maximizing binary patch for that specific query.
struct Witness {
  static let sigma = 60.50942
  static let v = sigma * sigma / 1024 - 0.25
  static func kernel(_ v: Double) -> [Double] {
    let a = Knots.taps(v)
    return (0..<361).map { a[$0 / 19] * a[$0 % 19] }
  }
  static func blend(_ version: Version) -> [Double] {
    let x = version.knots
    let i = x.lastIndex { $0 <= v }!
    let m = Double(version.m)
    let t = (((v - x[i]) / (x[i + 1] - x[i])) * m).rounded() / m
    let a = kernel(x[i])
    let b = kernel(x[i + 1])
    return (0..<361).map { a[$0] + t * (b[$0] - a[$0]) }
  }
  static let ref = kernel(v)
  static let image = zip(blend(.invalid), ref).map { a, b in a > b ? 1.0 : 0.0 }
  static func evaluate(_ k: [Double]) -> Double { 255 * zip(k, image).map(*).reduce(0, +) }
  static func run(_ e: Engine) throws -> String {
    var text = "storage,bits,levels,sigma,leftIndex,step,gpuCode,targetCode,error,idealError\n"
    let src = try e.texture(19, 19, .rgba32Float, shared: true)
    let data = image.map { SIMD4<Float>(repeating: Float($0)) }
    src.replace(
      region: MTLRegionMake2D(0, 0, 19, 19), mipmapLevel: 0, withBytes: data, bytesPerRow: 19 * 16)
    let target = evaluate(ref)
    for f in [MTLPixelFormat.rgba32Float, .rgba16Float] {
      for version in Version.allCases {
        let s = try Stack(e, 19, 19, f, version.count)
        let c = try e.cmd()
        try s.build(e, c, src, version)
        var q = Float(v)
        let output = e.device.makeBuffer(length: 16, options: .storageModeShared)!
        try c.compute(e.probe, [s.fields], 1, 1) {
          $0.setBuffer(e.coefficients[version], offset: 0, index: 0)
          $0.setBytes(&q, length: 4, index: 1)
          $0.setBuffer(output, offset: 0, index: 2)
        }
        try e.wait(c)
        let r = output.contents().load(as: SIMD4<Float>.self)
        let a = abs(Double(r.z) - target)
        let b = abs(evaluate(blend(version)) - target)
        text +=
          "\(f == .rgba32Float ? 32 : 16),\(version.bits),\(version.count),\(sigma),\(Int(r.x)),\(Int(r.w)),\(r.z),\(target),\(a),\(b)\n"
      }
    }
    return text
  }
}

func png(_ bytes: [UInt8], _ f: Setting, _ url: URL) throws {
  let info = CGBitmapInfo.byteOrder32Little.union(
    CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
  guard let data = CGDataProvider(data: Data(bytes) as CFData),
    let img = CGImage(
      width: f.width, height: f.height, bitsPerComponent: 8, bitsPerPixel: 32,
      bytesPerRow: f.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info,
      provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
    let dest = CGImageDestinationCreateWithURL(
      url as CFURL, UTType.png.identifier as CFString, 1, nil)
  else { throw LabError.resource }
  CGImageDestinationAddImage(dest, img, nil)
  guard CGImageDestinationFinalize(dest) else { throw LabError.resource }
}
