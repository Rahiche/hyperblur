import MetalKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct GlassHarborApp: App {
  var body: some Scene {
    #if os(macOS)
      WindowGroup("Glass Harbor • HyperBlurMetal") {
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
    view.preferredFramesPerSecond = 60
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
