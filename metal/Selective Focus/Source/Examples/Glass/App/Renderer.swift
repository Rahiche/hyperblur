import HyperBlurMetal
import MetalKit

final class Renderer: NSObject, MTKViewDelegate {
  let studio: Studio
  let ui: Readout
  private var track: Track?
  private let slots = DispatchSemaphore(value: 3)
  private var trial: Trial?
  private var destination: URL?
  private var done = false

  private var motion = 0.0, last = 0.0
  private var focusY: Float = 0.5, tilt: Float = 0
  private var stamps = [Double]()
  private var updated = 0.0
  var targetTime: Double?

  init(device: MTLDevice, ui: Readout) throws {
    self.ui = ui
    studio = try Studio(device)
    super.init()
    #if os(macOS)
      let env = ProcessInfo.processInfo.environment
      if let path = env["FOCUS_OFFLINE"] {
        try offline(studio, URL(fileURLWithPath: path))
        exit(0)
      }
      if let path = env["FOCUS_CHECK"] {
        try verify(studio, URL(fileURLWithPath: path))
        exit(0)
      }
      if let path = env["FOCUS_TEST"] {
        destination = URL(fileURLWithPath: path)
        trial = Trial(confirm: env["CONFIRM"] != nil)
      }
    #endif
  }

  #if HARBOR_GAME_LOOP && os(iOS)
    func startGameLoop() {
      guard trial == nil, !done else { return }
      do {
        let docs = try FileManager.default.url(
          for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = docs.appendingPathComponent("GameLoopResults", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        destination = dir.appendingPathComponent("frames.csv")
        #if CONFIRM
          trial = Trial(confirm: true)
        #else
          trial = Trial(confirm: false)
        #endif
      } catch { print(error) }
    }
  #endif

  func down(_ p: CGPoint, size: CGSize) {
    guard trial == nil else { return }
    ui.auto = false
    focusY = Float(p.y / size.height)
    tilt = Float(p.x / size.width - 0.5) * 0.85
  }
  func move(_ p: CGPoint, size: CGSize) { down(p, size: size) }
  func up() {}
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

  func draw(in view: MTKView) {
    guard !done, view.bounds.width > 2, view.bounds.height > 2 else { return }
    let now = CACurrentMediaTime()
    let tick = targetTime ?? now
    if !ui.paused && last > 0 { motion += min(0.06, max(0, tick - last)) }
    last = tick
    var time = motion
    var elapsed = -1.0
    var config = Segment(format: ui.format, method: ui.method)
    if trial != nil {
      if trial!.start == nil { trial!.start = now + 2 }
      let age = now - trial!.start!
      let span = trial!.warm + trial!.duration
      let block = max(0, Int(floor(age / span)))
      if block >= trial!.schedule.count {
        if age - Double(trial!.schedule.count) * span > 0.7 {
          done = true
          do { try Row.write(trial!.rows, destination!) } catch { print(error) }
          #if os(macOS)
            NSApp.terminate(nil)
          #elseif HARBOR_GAME_LOOP
            #if CONFIRM
              let f = trial!.schedule[0].format
              track = nil
              do { try verify(studio, destination!.deletingLastPathComponent(), one: f) } catch {
                print(error)
              }
            #endif
            UIApplication.shared.open(URL(string: "firebase-game-loop-complete://")!)
          #endif
        }
        return
      }
      trial!.current = block
      config = trial!.schedule[block]
      elapsed = age - Double(block) * span - trial!.warm
      time = elapsed
    }
    guard slots.wait(timeout: .now()) == .success else { return }
    var sent = false
    defer { if !sent { slots.signal() } }
    #if os(macOS)
      let screen = view.window?.screen
      let scale = screen?.backingScaleFactor ?? 2
    #else
      let screen = view.window?.screen
      let scale = screen?.scale ?? 3
    #endif
    let hz = screen?.maximumFramesPerSecond ?? 60
    let size = CGSize(
      width: round(view.bounds.width * scale), height: round(view.bounds.height * scale))
    if size != view.drawableSize { view.drawableSize = size }
    do {
      if track?.format != config.format {
        track = try Track(studio, config.format)
      }
      guard let track, let drawable = view.currentDrawable,
        let pass = view.currentRenderPassDescriptor,
        let cmd = studio.queue.makeCommandBuffer()
      else { return }
      let auto = ui.auto || trial != nil
      try track.encode(cmd, config.method, time, auto ? nil : focusY, auto ? nil : tilt)
      try track.show(cmd, pass)
      let row = Row(
        trial?.current ?? 0, config, hz, Int(size.width), Int(size.height), elapsed, tick)
      if elapsed >= 0 { trial?.rows.append(row) }
      cmd.addCompletedHandler { [slots] buf in
        slots.signal()
        guard buf.status == .completed else {
          print(String(describing: buf.error))
          return
        }
        let ms = (buf.gpuEndTime - buf.gpuStartTime) * 1000
        DispatchQueue.main.async { row.gpu = ms }
      }
      drawable.addPresentedHandler { [weak self] d in
        let stamp = d.presentedTime
        DispatchQueue.main.async {
          row.stamp = stamp
          guard let self, self.trial == nil, stamp > 0 else { return }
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
