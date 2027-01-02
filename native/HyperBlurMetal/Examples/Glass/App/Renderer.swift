import HyperBlurMetal
import MetalKit

final class Renderer: NSObject, MTKViewDelegate {
  let studio: Studio
  let ui: Readout
  var targetTime: Double?
  private var track: Track?
  private var running = false
  private var focusY: Float = 0.5, tilt: Float = 0
  private var motion = 0.0, last = 0.0, updated = 0.0
  private var stamps = [Double]()
  private let slots = DispatchSemaphore(value: 3)
  init(device: MTLDevice, ui: Readout) throws {
    self.ui = ui
    studio = try Studio(device: device)
    super.init()
    #if os(macOS)
      let env = ProcessInfo.processInfo.environment
      if let path = env["FOCUS_TEST"] {
        do {
          try Study(
            studio, URL(fileURLWithPath: path), confirm: env["CONFIRM"] != nil,
            quick: env["QUICK"] != nil
          ).run()
          exit(0)
        } catch {
          print(error)
          exit(1)
        }
      }
    #endif
  }
  #if HARBOR_GAME_LOOP && os(iOS)
    func startGameLoop() {
      guard !running else { return }
      running = true
      track = nil
      let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("GameLoopResults")
      #if CONFIRM
        let confirm = true
      #else
        let confirm = false
      #endif
      DispatchQueue.global(qos: .userInitiated).async { [studio] in
        do { try Study(studio, folder, confirm: confirm).run() } catch {
          try? Data(String(describing: error).utf8).write(
            to: folder.appendingPathComponent("failure.txt"))
        }
        DispatchQueue.main.async {
          UIApplication.shared.open(URL(string: "firebase-game-loop-complete://")!)
        }
      }
    }
  #endif
  func down(_ p: CGPoint, size: CGSize) {
    ui.iris = false
    ui.auto = false
    focusY = Float(p.y / size.height)
    tilt = Float(p.x / size.width - 0.5) * 0.85
  }
  func move(_ p: CGPoint, size: CGSize) { down(p, size: size) }
  func up() {}
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
  func draw(in view: MTKView) {
    guard !running, view.bounds.width > 2, view.bounds.height > 2,
      slots.wait(timeout: .now()) == .success
    else { return }
    var sent = false
    defer { if !sent { slots.signal() } }
    let tick = targetTime ?? CACurrentMediaTime()
    if !ui.paused && last > 0 { motion += min(0.06, max(0, tick - last)) }
    last = tick
    #if os(macOS)
      let scale = view.window?.screen?.backingScaleFactor ?? 2
    #else
      let scale = view.window?.screen.scale ?? 3
    #endif
    let size = CGSize(
      width: round(view.bounds.width * scale), height: round(view.bounds.height * scale))
    if size != view.drawableSize { view.drawableSize = size }
    do {
      if track?.format != ui.format { track = try Track(studio, ui.format) }
      guard let track, let drawable = view.currentDrawable,
        let pass = view.currentRenderPassDescriptor, let cmd = studio.queue.makeCommandBuffer()
      else { return }
      let pose = Pose(
        time: Float(motion), iris: ui.iris, scene: ui.scene, center: ui.auto ? nil : focusY,
        slope: ui.auto ? nil : tilt)
      track.generate(cmd, pose)
      try track.render(cmd, pose, ui.method, pass)
      cmd.addCompletedHandler { [slots] _ in slots.signal() }
      drawable.addPresentedHandler { [weak self] d in
        let stamp = d.presentedTime
        DispatchQueue.main.async {
          guard let self, stamp > 0 else { return }
          self.stamps.append(stamp)
          self.stamps.removeAll { $0 < stamp - 1 }
          if stamp - self.updated > 0.35, let first = self.stamps.first, stamp - first > 0.2 {
            self.updated = stamp
            self.ui.status = String(
              format: "%.1f fps", Double(self.stamps.count - 1) / (stamp - first))
          }
        }
      }
      cmd.present(drawable)
      cmd.commit()
      sent = true
    } catch { print(error) }
  }
}
