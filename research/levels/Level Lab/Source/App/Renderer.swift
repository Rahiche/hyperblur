import MetalKit
import SwiftUI

final class Screen: ObservableObject {
  @Published var choice = 0
  @Published var preset = 0
  @Published var paused = false
  @Published var photo = 0
  @Published var hand: SIMD2<Float>?
  @Published var busy = false
  @Published var status = ""
  @Published var error = ""
  @Published var last: [Int: Bench] = [:]
  @Published var live = ""
  @Published var probe = ""
  weak var renderer: Renderer?
  var f: Setting { Setting.presets[preset] }
  func benchmark() { renderer?.benchmark() }
}

final class Renderer: NSObject, MTKViewDelegate {
  let ui: Screen, e: Engine
  var frame: Frame?, first: Stack?, second: Stack?, alternate: MTLTexture?
  var time = 0.0, prev = 0.0, update = 0.0, values = [Double](), ticket = 0
  let semaphore = DispatchSemaphore(value: 2)
  var accepted = false
  init(_ device: MTLDevice, _ ui: Screen) throws {
    self.ui = ui
    e = try Engine(device)
    super.init()
    ui.renderer = self
    #if os(macOS)
      let env = ProcessInfo.processInfo.environment
      if let folder = env["LAB_RESULTS"] {
        let rev = env["LAB_REVERSE"] != nil
        try suite(e, URL(fileURLWithPath: folder), rev, Int(env["LAB_COUNT"] ?? "96")!) {
          print($0)
        }
        exit(0)
      }
    #endif
  }
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
  func draw(in view: MTKView) {
    let now = CACurrentMediaTime()
    if !ui.paused && prev > 0 { time += min(0.05, now - prev) }
    prev = now
    guard !ui.busy, !accepted, view.bounds.width > 4, view.bounds.height > 4,
      semaphore.wait(timeout: .now()) == .success
    else { return }
    var sent = false
    defer { if !sent { semaphore.signal() } }
    do {
      let choice = ui.choice
      let f = ui.f
      let key = ui.preset * 100 + choice * 10 + ui.photo
      if key != ticket {
        ticket = key
        values = []
        ui.live = ""
      }
      if frame?.f != f {
        releaseFrames()
        frame = try Frame(e, f)
      }
      guard let frame, let drawable = view.currentDrawable,
        let pass = view.currentRenderPassDescriptor
      else { return }
      if choice < 2 {
        second = nil
        alternate = nil
      }
      if first?.fields.arrayLength != (choice == 1 ? 6 : 7) {
        first = try frame.stack(choice == 1 ? .compact : .baseline)
      }
      if choice >= 2 && second == nil {
        second = try frame.stack(.compact)
        alternate = try e.texture(f.width, f.height, .bgra8Unorm)
      }
      let pose = Pose(time, focus: ui.hand, photo: ui.photo)
      let c = try e.cmd()
      try frame.prepare(c, pose)
      try frame.render(c, pose, choice == 1 ? .compact : .baseline, first!)
      if choice >= 2 { try frame.render(c, pose, .compact, second!, to: alternate) }
      try e.displayFrame(c, pass, frame.out, alternate, max(0, choice - 1))
      c.present(drawable)
      let slots = semaphore
      c.addCompletedHandler { [weak self] cmd in
        slots.signal()
        let ms = (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
        DispatchQueue.main.async {
          guard let self, !self.ui.busy, self.ticket == key else { return }
          if let err = cmd.error {
            self.ui.error = err.localizedDescription
            return
          }
          if ms > 0 { self.values.append(ms) }
          if self.values.count > 45 { self.values.removeFirst() }
          if now - self.update > 0.28 && self.values.count > 4 {
            self.update = now
            self.ui.live = fmt(median(self.values), 2) + " ms"
          }
        }
      }
      sent = true
      c.commit()
    } catch { ui.error = String(describing: error) }
  }
  func releaseFrames() {
    first = nil
    second = nil
    alternate = nil
    frame = nil
  }
  func benchmark(_ job: URL? = nil) {
    guard !ui.busy, !accepted else { return }
    let index = ui.preset
    ui.busy = true
    ui.error = ""
    ui.status = "Warming up"
    ui.live = ""
    values.removeAll()
    releaseFrames()
    if job != nil { accepted = true }
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      func progress(_ s: String) { DispatchQueue.main.async { self.ui.status = s } }
      do {
        if let job {
          let dir = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
          ).appendingPathComponent("GameLoopResults")
          #if REVERSED
            let reverse = true
          #else
            let reverse =
              URLComponents(url: job, resolvingAgainstBaseURL: false)?.queryItems?.contains {
                $0.name == "scenario" && $0.value == "2"
              } ?? false
          #endif
          do { try suite(e, dir, reverse, 96, progress: progress) } catch {
            try? String(describing: error).write(
              to: dir.appendingPathComponent("failure.txt"), atomically: true, encoding: .utf8)
            throw error
          }
        } else {
          let rows = try Witness.run(e)
          let result = try measure(
            e, Setting.presets[index], 96, false, nil, false, progress: progress)
          DispatchQueue.main.async {
            self.ui.last[index] = result
            self.ui.probe = rows
            self.ui.busy = false
            self.ui.status = ""
          }
        }
      } catch {
        let detail = String(describing: error)
        DispatchQueue.main.async {
          self.ui.error = detail
          self.ui.busy = false
        }
      }
      #if PHONE_LAB && os(iOS)
        if job != nil {
          DispatchQueue.main.async {
            UIApplication.shared.open(URL(string: "firebase-game-loop-complete://")!)
          }
        }
      #endif
    }
  }
}

final class GlassView: MTKView { var engine: Renderer? }
struct Preview: View {
  @ObservedObject var ui: Screen
  var body: some View { Drawable(ui: ui).aspectRatio(16 / 9, contentMode: .fit) }
}
struct Drawable {
  let ui: Screen
  @MainActor func make() -> GlassView {
    let gpu = MTLCreateSystemDefaultDevice()
    let view = GlassView(frame: .zero, device: gpu)
    view.colorPixelFormat = .bgra8Unorm
    view.preferredFramesPerSecond = 60
    do {
      guard let gpu else { throw LabError.resource }
      let renderer = try Renderer(gpu, ui)
      view.engine = renderer
      view.delegate = renderer
    } catch {
      let msg = String(describing: error)
      DispatchQueue.main.async {
        ui.error = msg
        print(msg)
      }
    }
    return view
  }
}
#if os(macOS)
  extension Drawable: NSViewRepresentable {
    func makeNSView(context: Context) -> GlassView { make() }
    func updateNSView(_ v: GlassView, context: Context) {}
  }
#else
  extension Drawable: UIViewRepresentable {
    func makeUIView(context: Context) -> GlassView { make() }
    func updateUIView(_ v: GlassView, context: Context) {}
  }
#endif
