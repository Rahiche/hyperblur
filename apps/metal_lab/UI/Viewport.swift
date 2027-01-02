import MetalKit
import SwiftUI

enum Side: String, CaseIterable {
  case image = "Original"
  case mps = "MPS"
  case ci = "Core Image"
  var method: Method? { self == .image ? nil : self == .mps ? .mps : .ci }
}

enum Layout: String, CaseIterable {
  case wipe = "Wipe"
  case pair = "Pair"
  case solo = "Full"
}

struct Selection: Equatable {
  var scene = Scene.tokyo
  var file: URL?
  var size = Size.hd
  var strength = 16
}

struct Display: Equatable {
  var selection = Selection()
  var side = Side.image
  var layout = Layout.wipe
  var fraction = 0.42
  var motion = false
}

struct Viewport: NSViewRepresentable {
  let gpu: GPU
  let display: Display
  let failure: (Error) -> Void

  func makeCoordinator() -> Renderer { Renderer(gpu, failure) }
  func makeNSView(context: Context) -> MTKView {
    let v = MTKView(frame: .zero, device: gpu.device)
    v.colorPixelFormat = .bgra8Unorm
    v.framebufferOnly = false
    v.colorspace = rgb
    v.isPaused = true
    v.enableSetNeedsDisplay = false
    v.preferredFramesPerSecond = 60
    v.delegate = context.coordinator
    return v
  }
  func updateNSView(_ v: MTKView, context: Context) {
    let r = context.coordinator
    if display != r.display {
      r.display = display
      v.isPaused = !display.motion
      if v.isPaused { v.draw() }
    }
  }
}

final class Renderer: NSObject, MTKViewDelegate {
  let gpu: GPU
  let failure: (Error) -> Void
  var display: Display?
  private var cached: Display?
  private var src, moving, lhs, rhs: MTLTexture?
  private var compare, blur: Operation?
  private var pan, show: MTLComputePipelineState?
  private let slots = DispatchSemaphore(value: 3)

  init(_ gpu: GPU, _ failure: @escaping (Error) -> Void) {
    self.gpu = gpu
    self.failure = failure
  }
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
    if view.isPaused { DispatchQueue.main.async { [weak view] in view?.draw() } }
  }
  func draw(in view: MTKView) {
    guard let config = display, let drawable = view.currentDrawable else { return }
    guard slots.wait(timeout: .now()) == .success else {
      if view.isPaused {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak view] in view?.draw() }
      }
      return
    }
    do {
      let pick = config.selection
      let s = pick.size
      let old = cached?.selection
      let resize = s != old?.size
      let load = resize || pick.scene != old?.scene || pick.file != old?.file
      let rebuild = resize || pick.strength != old?.strength || cached?.side != config.side
      if pan == nil || show == nil {
        let library = try gpu.device.makeDefaultLibrary(bundle: .main)
        guard let a = library.makeFunction(name: "panImage"),
          let b = library.makeFunction(name: "showPair")
        else { throw Failure.command }
        pan = try gpu.device.makeComputePipelineState(function: a)
        show = try gpu.device.makeComputePipelineState(function: b)
      }
      if load { src = try gpu.upload(s, pick.scene.pixels(s, url: pick.file)) }
      if resize {
        moving = try gpu.texture(s)
        lhs = try gpu.texture(s)
        rhs = try gpu.texture(s)
      }
      if rebuild {
        blur = try gpu.operation(.hyper, s, Float(pick.strength))
        compare = try config.side.method.map { try gpu.operation($0, s, Float(pick.strength)) }
      }
      guard let src, let moving, let lhs, let rhs, let blur, let pan, let show,
        let c = gpu.queue.makeCommandBuffer()
      else { throw Failure.command }
      if config.motion {
        let t = CACurrentMediaTime()
        let x = sin(t * 0.7) * Double(s.w) * 0.05
        let y = cos(t * 0.41) * Double(s.h) * 0.04
        try Stream.dispatch(c, pan, [src, moving], SIMD2(Float(x), Float(y)))
      }
      let input = config.motion ? moving : src
      if config.motion || cached?.motion == true || load || rebuild {
        try blur(c, input, rhs)
        try compare?(c, input, lhs)
      }
      let split = config.layout == .solo ? 0 : config.layout == .pair ? 0.5 : config.fraction
      try Stream.dispatch(
        c, show, [compare == nil ? input : lhs, rhs, drawable.texture],
        SIMD2(Float(split), config.layout == .pair ? 1 : 0))
      c.present(drawable)
      c.addCompletedHandler { [slots, failure] cmd in
        slots.signal()
        if let err = cmd.error { failure(err) }
      }
      c.commit()
      cached = config
    } catch {
      slots.signal()
      cached = nil
      view.isPaused = true
      failure(error)
    }
  }
}
