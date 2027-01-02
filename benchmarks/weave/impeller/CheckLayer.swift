import Cocoa
import IOSurface
import Metal
import QuartzCore

private func cropGrid(_ w: Int, _ h: Int) -> CGRect {
  CGRect(x: 0.5 / CGFloat(w), y: 0.5 / CGFloat(h), width: 1.0 / 32, height: 1.0 / 32)
}

// Offline quality and motion only. Use a real Core Animation render
// of the packed IOSurface, including the crop and interpolation. Dart
// waits for the tagged picture first, so its knots are complete here.
private func compose(_ knots: MTLTexture, _ w: Int, _ h: Int) -> Data {
  precondition(knots.pixelFormat == .bgra8Unorm)
  let gpu = knots.device
  let surface = IOSurfaceCreate(
    [
      kIOSurfaceWidth: w, kIOSurfaceHeight: h, kIOSurfaceBytesPerElement: 4,
      kIOSurfacePixelFormat: 0x4247_5241,
    ] as CFDictionary)!
  let desc = MTLTextureDescriptor.texture2DDescriptor(
    pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
  desc.storageMode = .shared
  desc.usage = [.shaderRead, .renderTarget, .shaderWrite]
  let src = gpu.makeTexture(descriptor: desc, iosurface: surface, plane: 0)!
  let dst = gpu.makeTexture(descriptor: desc)!
  let queue = gpu.makeCommandQueue()!
  let cb = queue.makeCommandBuffer()!
  let e = cb.makeBlitCommandEncoder()!
  e.copy(
    from: knots, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(),
    sourceSize: MTLSize(width: knots.width, height: knots.height, depth: 1), to: src,
    destinationSlice: 0, destinationLevel: 0, destinationOrigin: .init())
  e.endEncoding()
  cb.commit()
  cb.waitUntilCompleted()
  let ca = CARenderer(mtlTexture: dst, options: [kCARendererMetalCommandQueue: queue])
  let layer = CALayer()
  CATransaction.begin()
  CATransaction.setDisableActions(true)
  layer.frame = CGRect(x: 0, y: 0, width: w, height: h)
  layer.contents = surface
  layer.contentsRect = cropGrid(w, h)
  layer.magnificationFilter = .linear
  let root = CALayer()
  root.isGeometryFlipped = true
  root.frame = layer.bounds
  root.addSublayer(layer)
  ca.layer = root
  ca.bounds = layer.bounds
  CATransaction.commit()
  CATransaction.flush()
  ca.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
  ca.addUpdate(ca.bounds)
  ca.render()
  ca.endFrame()
  let bytes = readLayer(dst, queue)
  ca.layer = nil
  return bytes
}

private func readLayer(_ dst: MTLTexture, _ queue: MTLCommandQueue) -> Data {
  let w = dst.width
  let h = dst.height
  let fence = queue.makeCommandBuffer()!
  fence.commit()
  fence.waitUntilCompleted()
  var bytes = Data(count: 4 * w * h)
  bytes.withUnsafeMutableBytes {
    // CARenderer's Metal destination starts at the bottom row.
    for y in 0..<h {
      dst.getBytes(
        $0.baseAddress!.advanced(by: 4 * w * (h - 1 - y)), bytesPerRow: 4 * w,
        from: MTLRegionMake2D(0, y, w, 1), mipmapLevel: 0)
    }
  }
  return bytes
}

// Optional live sensitivity test. Mirror every actual handoff into
// an independent full-size render target on the producer's serial queue.
// The operating system will still composite the original window separately.
private let capture = ProcessInfo.processInfo.environment["HB_CAPTURE"] == "1"
private let mirror = ProcessInfo.processInfo.environment["HB_MIRROR"] == "1"
private final class LayerMirror {
  private let renderer: CARenderer
  private let dst: MTLTexture
  func pixels() -> Data { readLayer(dst, queue) }
  private let content = CALayer()
  private let queue: MTLCommandQueue
  init(_ queue: MTLCommandQueue, _ w: Int, _ h: Int) {
    self.queue = queue
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    d.storageMode = capture ? .shared : .private
    d.usage = [.shaderRead, .shaderWrite, .renderTarget]
    dst = queue.device.makeTexture(descriptor: d)!
    renderer = CARenderer(mtlTexture: dst, options: [kCARendererMetalCommandQueue: queue])
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let root = CALayer()
    root.isGeometryFlipped = true
    root.frame = CGRect(x: 0, y: 0, width: w, height: h)
    content.frame = root.bounds
    content.magnificationFilter = .linear
    root.addSublayer(content)
    renderer.layer = root
    renderer.bounds = root.bounds
    CATransaction.commit()
  }
  func draw(_ surface: IOSurfaceRef, _ crop: CGRect, after buffer: MTLCommandBuffer, at show: Int64)
  {
    precondition(buffer.commandQueue === queue)
    precondition(
      buffer.status == .committed || buffer.status == .scheduled || buffer.status == .completed)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    content.contents = surface
    content.contentsRect = crop
    CATransaction.commit()
    CATransaction.flush()
    MetalTiming.shared.mirrorTime = show
    renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
    renderer.addUpdate(renderer.bounds)
    renderer.render()
    renderer.endFrame()
    MetalTiming.shared.mirrorTime = nil
  }
}
