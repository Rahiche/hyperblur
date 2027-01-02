import MetalKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct GlassHarborApp: App {
  var body: some Scene {
    #if os(macOS)
      WindowGroup("Glass Harbor 120 • HyperBlurMetal") {
        Player().frame(minWidth: 740, minHeight: 425)
      }
      .defaultSize(width: 1152, height: 648)
      .windowResizability(.contentMinSize)
    #else
      WindowGroup { Player() }
    #endif
  }
}

private struct Player: View {
  @State private var gameLoop = false
  @State private var choose = false
  @State private var url = Film.sintel.url
  @State private var selection = UUID()
  @State private var problem: String?
  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      if let problem {
        Text(problem).foregroundColor(.white).padding()
      } else {
        Surface(
          url: url, selection: selection, choose: $choose, problem: $problem, gameLoop: gameLoop
        )
        #if HARBOR_GAME_LOOP && os(iOS)
          .aspectRatio(16.0 / 9.0, contentMode: .fit)
          .onOpenURL { request in
            if request.scheme == "firebase-game-loop" { gameLoop = true }
          }
        #endif
      }
    }
    .fileImporter(isPresented: $choose, allowedContentTypes: [.movie]) { result in
      if let selected = try? result.get() {
        url = selected
        selection = UUID()
      }
    }
    .preferredColorScheme(.dark)
  }
}

private final class CanvasView: MTKView {
  var engine: Renderer?
  var current: UUID?
  #if os(macOS)
    private var ticks: AnyObject?
    private var requested = 120
    private var lastScreenRate = 0
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if #available(macOS 14.0, *) {
        (ticks as? CADisplayLink)?.invalidate()
        ticks = nil
        guard window != nil else { return }
        isPaused = true
        let link = displayLink(target: self, selector: #selector(redraw(_:)))
        ticks = link
        setTarget(requested)
        link.add(to: .main, forMode: .common)
      }
    }
    func setTarget(_ fps: Int) {
      requested = fps
      if #available(macOS 14.0, *) {
        lastScreenRate = window?.screen?.maximumFramesPerSecond ?? 0
        let hz = Float(min(fps, lastScreenRate > 0 ? lastScreenRate : 120))
        (ticks as? CADisplayLink)?.preferredFrameRateRange = CAFrameRateRange(
          minimum: hz, maximum: hz, preferred: hz)
      } else {
        preferredFramesPerSecond = fps
      }
    }
    @available(macOS 14.0, *)
    @objc private func redraw(_ link: CADisplayLink) {
      if window?.screen?.maximumFramesPerSecond != lastScreenRate { setTarget(requested) }
      engine?.targetTime = link.targetTimestamp
      draw()
    }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
      engine?.down(convert(event.locationInWindow, from: nil), size: bounds.size)
    }
    override func mouseDragged(with event: NSEvent) {
      engine?.move(convert(event.locationInWindow, from: nil), size: bounds.size)
    }
    override func mouseUp(with event: NSEvent) { engine?.up() }
  #else
    // Drive MTKView explicitly on ProMotion so we have a target timestamp
    // for each animation sample, even if the drawing callback starts late.
    private var displayLink: CADisplayLink?
    private var requested = 120
    override func didMoveToWindow() {
      super.didMoveToWindow()
      displayLink?.invalidate()
      displayLink = nil
      guard window != nil else { return }
      isPaused = true
      let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
      displayLink = link
      setTarget(requested)
      link.add(to: .main, forMode: .common)
    }
    func setTarget(_ fps: Int) {
      requested = fps
      let hz = Float(min(fps, window?.screen.maximumFramesPerSecond ?? 120))
      displayLink?.preferredFrameRateRange = CAFrameRateRange(
        minimum: hz, maximum: hz, preferred: hz)
    }
    @objc private func tick(_ link: CADisplayLink) {
      engine?.targetTime = link.targetTimestamp
      draw()
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
      if let touch = touches.first { engine?.down(touch.location(in: self), size: bounds.size) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
      if let touch = touches.first { engine?.move(touch.location(in: self), size: bounds.size) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { engine?.up() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { engine?.up() }
  #endif
}

private struct Surface {
  let url: URL
  let selection: UUID
  @Binding var choose: Bool
  @Binding var problem: String?
  var gameLoop: Bool

  @MainActor func make() -> CanvasView {
    let gpu = MTLCreateSystemDefaultDevice()
    let view = CanvasView(frame: .zero, device: gpu)
    view.autoResizeDrawable = false
    #if os(macOS)
      if #available(macOS 14.0, *) {
        view.isPaused = true
      } else {
        view.preferredFramesPerSecond = 120
      }
    #else
      view.isPaused = true
    #endif
    view.colorPixelFormat = .bgra8Unorm
    #if os(macOS)
      view.framebufferOnly = ProcessInfo.processInfo.environment["GLASS_RECORD"] == nil
    #elseif HARBOR_GAME_LOOP
      view.framebufferOnly = false
    #endif
    do {
      guard let gpu else { throw CocoaError(.featureUnsupported) }
      let renderer = try Renderer(device: gpu, url: url)
      view.engine = renderer
      view.current = selection
      view.delegate = renderer
      renderer.openFile = { choose = true }
      renderer.pace = { [weak view] hz in
        view?.setTarget(hz)
      }
      renderer.pace?(renderer.rate)
    } catch {
      DispatchQueue.main.async {
        problem = "Glass Harbor requires a compatible Metal GPU. \(error)"
      }
    }
    return view
  }
  @MainActor func update(_ view: CanvasView) {
    #if HARBOR_GAME_LOOP && os(iOS)
      if gameLoop {
        view.engine?.startGameLoop()
        return
      }
    #endif
    guard view.current != selection else { return }
    view.current = selection
    view.engine?.load(url)
  }
}
#if os(macOS)
  extension Surface: NSViewRepresentable {
    func makeNSView(context: Context) -> CanvasView { make() }
    func updateNSView(_ view: CanvasView, context: Context) { update(view) }
  }
#else
  extension Surface: UIViewRepresentable {
    func makeUIView(context: Context) -> CanvasView { make() }
    func updateUIView(_ view: CanvasView, context: Context) { update(view) }
  }
#endif
