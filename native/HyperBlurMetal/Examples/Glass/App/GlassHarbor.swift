import MetalKit
import SwiftUI

@main
struct FocusApp: App {
  var body: some Scene {
    #if os(macOS)
      WindowGroup("Variable Blur • HyperBlurMetal") {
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
  @StateObject private var ui = Readout()
  @State private var gameLoop = false
  @State private var problem: String?
  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      if let problem {
        Text(problem).foregroundColor(.white).padding()
      } else {
        Surface(problem: $problem, gameLoop: gameLoop, ui: ui)
          .aspectRatio(16.0 / 9.0, contentMode: .fit)
          #if HARBOR_GAME_LOOP && os(iOS)

            .onOpenURL { request in
              if request.scheme == "firebase-game-loop" { gameLoop = true }
            }
          #endif
      }
    }
    .overlay(alignment: .bottom) {
      #if !HARBOR_GAME_LOOP
        if ProcessInfo.processInfo.environment["FOCUS_TEST"] == nil {
          HStack(spacing: 14) {
            Menu(ui.method.rawValue) {
              ForEach(Method.allCases, id: \.self) { m in Button(m.rawValue) { ui.method = m } }
            }.fixedSize()
            Menu(ui.format.name) {
              ForEach([1920, 2560, 3200, 3840], id: \.self) { w in
                ForEach([3, 4, 5, 6, 7], id: \.self) { n in
                  let fmt = Format(width: w, n: n)
                  Button(fmt.name) { ui.format = fmt }
                }
              }
            }.fixedSize()
            Menu(ui.iris ? "Iris" : ui.auto ? "Auto band" : "Manual band") {
              Button("Auto band") { ui.iris = false; ui.auto = true }
              Button("Manual band") { ui.iris = false; ui.auto = false }
              Button("Iris mask") { ui.iris = true }
              Divider()
              Button("Photos") { ui.scene = 0 }
              Button("Edge") { ui.scene = 1 }
              Button("Fine patterns") { ui.scene = 2 }
            }.fixedSize()
            Button {
              ui.paused.toggle()
            } label: {
              Image(systemName: ui.paused ? "play.fill" : "pause.fill")
            }
            Text(ui.status).monospacedDigit()
          }.font(.system(size: 13, weight: .medium)).padding(12).background(
            .ultraThinMaterial, in: Capsule()
          ).padding(.bottom, 14)
        }
      #endif
    }.preferredColorScheme(.dark)
  }
}

private final class CanvasView: MTKView {
  var engine: Renderer?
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
  @Binding var problem: String?
  var gameLoop: Bool
  let ui: Readout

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
    do {
      guard let gpu else { throw CocoaError(.featureUnsupported) }
      let renderer = try Renderer(device: gpu, ui: ui)
      view.engine = renderer
      view.delegate = renderer
      view.setTarget(120)
    } catch {
      DispatchQueue.main.async {
        problem = "Selective Focus requires a compatible Metal GPU. \(error)"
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
