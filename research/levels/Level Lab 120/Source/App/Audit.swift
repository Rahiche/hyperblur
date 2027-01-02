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

// Re-render exactly the logged animation times *after* collecting every
// measurement. No screen recording or video encoder runs during live trials.
// The files store one successive frame per source index. Use frames.csv to
// restore the intervals, rather than playing their 60 Hz container clock.
#if RECORD_TRACE || os(macOS) || !PHONE_LAB
  import AVFoundation

  func recordTrace(_ e: Engine, _ tr: Trial, _ folder: URL) throws {
    let w = 960
    let h = 540
    #if os(iOS) && !PHONE_LAB
      let choice = tr.config.groups[0].load
    #else
      let choice = SequencePlan.featured
    #endif
    let frame = try Frame(e, choice.setting)
    let spec = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    spec.storageMode = .shared
    spec.usage = .renderTarget
    guard let pic = e.device.makeTexture(descriptor: spec) else { throw LabError.resource }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = pic
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].loadAction = .dontCare
    var log = "bits,section,index,elapsed,presented\n"
    for mode in [Version.baseline, Version.compact] {
      let stack = try frame.stack(mode)
      #if WARMED
        let selected = tr.config.groups.lastIndex(where: { $0.load == choice && $0.mode == mode })
      #else
        let selected = tr.config.groups.firstIndex(where: { $0.load == choice && $0.mode == mode })
      #endif
      guard let group = selected
      else { throw LabError.setup("missing trace") }
      let seq = tr.events.filter { $0.section == group && $0.presented > 0 && $0.elapsed < 2.5 }
      guard seq.count > 30 else { throw LabError.setup("short trace") }
      let path = folder.appendingPathComponent("poses\(mode.bits).mp4")
      let writer = try AVAssetWriter(outputURL: path, fileType: .mp4)
      let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
          AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
          AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: 16_000_000, AVVideoAllowFrameReorderingKey: false,
            AVVideoMaxKeyFrameIntervalKey: 30,
          ],
        ])
      input.expectsMediaDataInRealTime = false
      let adapter = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
          kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ] as [String: Any])
      writer.add(input)
      guard writer.startWriting() else { throw writer.error ?? LabError.resource }
      writer.startSession(atSourceTime: .zero)
      guard let pool = adapter.pixelBufferPool else { throw LabError.resource }
      let deadline = CACurrentMediaTime() + 35
      for (j, r) in seq.enumerated() {
        try autoreleasepool {
          let c = try e.cmd()
          let p = Pose(r.elapsed)
          try frame.prepare(c, p)
          try frame.render(c, p, mode, stack)
          try e.displayFrame(c, pass, frame.out, nil, 0)
          try e.wait(c)
          while !input.isReadyForMoreMediaData {
            if writer.status != .writing || CACurrentMediaTime() > deadline {
              throw writer.error ?? LabError.resource
            }
            Thread.sleep(forTimeInterval: 0.002)
          }
          var px: CVPixelBuffer?
          guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &px) == kCVReturnSuccess, let px
          else { throw LabError.resource }
          CVPixelBufferLockBaseAddress(px, [])
          pic.getBytes(
            CVPixelBufferGetBaseAddress(px)!, bytesPerRow: CVPixelBufferGetBytesPerRow(px),
            from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
          CVPixelBufferUnlockBaseAddress(px, [])
          guard adapter.append(px, withPresentationTime: CMTime(value: Int64(j), timescale: 60))
          else { throw writer.error ?? LabError.resource }
          log += "\(mode.bits),\(group),\(j),\(r.elapsed),\(r.presented)\n"
        }
      }
      input.markAsFinished()
      let sem = DispatchSemaphore(value: 0)
      writer.finishWriting { sem.signal() }
      guard sem.wait(timeout: .now() + 12) == .success, writer.status == .completed else {
        throw writer.error ?? LabError.resource
      }
    }
    try log.write(to: folder.appendingPathComponent("poses.csv"), atomically: true, encoding: .utf8)
  }
#endif
