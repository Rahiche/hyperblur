import MetalKit
import SwiftUI

final class Screen: ObservableObject {
  @Published var mode: Version = .baseline
  static var recommended: Load {
    #if os(iOS) && !PHONE_LAB
      return UIDevice.current.userInterfaceIdiom == .pad ? Load(1120, 1920) : SequencePlan.featured
    #else
      return SequencePlan.featured
    #endif
  }
  @Published var load = Screen.recommended
  @Published var focus: SIMD2<Float>?
  @Published var paused = false
  @Published var info = "Warming up"
  @Published var fps = "—"
  @Published var error = ""
  @Published var trialStatus = ""
  @Published var report = [String]()
  @Published var cap = 0
  weak var renderer: Renderer?
}
final class Renderer: NSObject, MTKViewDelegate {
  let ui: Screen, e: Engine
  var frame: Frame?, stack: Stack?
  var targetTime: Double?
  var trial: Trial?
  let policy = ProcessInfo.processInfo.environment["PACE_POLICY"] ?? "standard"
  lazy var slots = DispatchSemaphore(value: policy == "latest" || policy == "direct" ? 1 : (policy == "two" ? 2 : 3))
  let tolerance = Double(ProcessInfo.processInfo.environment["PACE_WAIT"] ?? "0") ?? 0
  var offered: CAMetalDrawable?
  func target(_ view: MTKView) -> (CAMetalDrawable,MTLRenderPassDescriptor)? {
    if let offered {
      let rp = MTLRenderPassDescriptor()
      rp.colorAttachments[0].texture = offered.texture
      rp.colorAttachments[0].loadAction = .dontCare
      rp.colorAttachments[0].storeAction = .store
      return (offered,rp)
    }
    guard let d = view.currentDrawable, let rp = view.currentRenderPassDescriptor else { return nil }
    return (d,rp)
  }
  var time = 0.0, last = 0.0, latest = 0.0
  var previous: Block?, current = -2, token = 0
  var live = [Event]()
  var frozen = false
  var ended = false, completed = false
  init(_ device: MTLDevice, _ ui: Screen) throws {
    self.ui = ui
    e = try Engine(device)
    super.init()
    ui.renderer = self
    #if os(iOS) && !PHONE_LAB && !targetEnvironment(simulator)
      if let (plan, url) = SequencePlan.tethered() {
        trial = Trial(plan, url)
        UIDevice.current.isBatteryMonitoringEnabled = true
      }
    #endif
    #if os(macOS)
      let env = ProcessInfo.processInfo.environment
      if let dir = env["MOTION_TEST"] {
        let f = SequencePlan.featured
        let s = SequencePlan(
          warm: 0.7, seconds: 2,
          groups: [.baseline, .compact, .compact, .baseline].map { Block(load: f, mode: $0) })
        trial = Trial(s, URL(fileURLWithPath: dir))
      }
    #endif
  }
  func start(_ lab: Bool = false) {
    guard trial == nil, !completed else { return }
    frozen = false
    var dir: URL?
    if lab {
      dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        .appendingPathComponent("GameLoopResults")
    }
    ui.report = []
    ui.focus = nil
    ui.paused = false
    ui.error = ""
    ui.trialStatus = "Preparing"
    trial = Trial(lab ? .lab() : .abba(ui.load), dir)
    ended = false
  }
  func finish(_ run: Trial) {
    guard !ended else { return }
    ended = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.70) { [self] in
      do { try run.save(e.device.name) } catch { ui.error = String(describing: error) }
      if let dir = run.folder {
        #if os(iOS) && !PHONE_LAB
          let policy = ProcessInfo.processInfo.environment["PACE_POLICY"] ?? "standard"
          let status =
            "policy=\(policy) waitMs=\(tolerance) lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled) battery=\(UIDevice.current.batteryLevel) chargeState=\(UIDevice.current.batteryState.rawValue) idleDisabled=\(UIApplication.shared.isIdleTimerDisabled)"
          try? status.write(
            to: dir.appendingPathComponent("status.txt"), atomically: true, encoding: .utf8)
          UIDevice.current.isBatteryMonitoringEnabled = false
        #endif
        self.frame = nil
        self.stack = nil
        self.completed = true
        let finishJob: () -> Void = {
          #if os(macOS)
            NSApp.terminate(nil)
          #elseif os(iOS) && !PHONE_LAB
            self.ui.report =
              run.config.groups.allSatisfy({ $0.load == run.config.groups[0].load })
              ? [run.summary(.baseline), run.summary(.compact)] : []
            self.ui.trialStatus = ""
            self.ui.paused = true
            self.ui.info = "Tap play"
            self.ui.fps = "—"
            self.trial = nil
            self.completed = false
            self.ended = false
          #elseif PHONE_LAB
            UIApplication.shared.open(URL(string: "firebase-game-loop-complete://")!)
          #endif
        }
        #if os(iOS) && !PHONE_LAB
          guard ProcessInfo.processInfo.environment["PACE_CLIP"] == "1" else {
            finishJob()
            return
          }
          self.ui.trialStatus = "Saving"
        #endif
        #if RECORD_TRACE || os(macOS) || !PHONE_LAB
          DispatchQueue.global(qos: .userInitiated).async { [self] in
            do { try recordTrace(e, run, dir) } catch {
              try? String(describing: error).write(
                to: dir.appendingPathComponent("failure.txt"), atomically: true, encoding: .utf8)
            }
            DispatchQueue.main.async { finishJob() }
          }
        #else
          finishJob()
        #endif
        return
      }
      ui.report = [run.summary(.baseline), run.summary(.compact)]
      ui.trialStatus = ""
      trial = nil
      ended = false
    }
  }
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
  func draw(in view: MTKView) {
    guard !completed, !ended, view.bounds.width > 2, view.bounds.height > 2 else { return }
    if ui.paused && trial == nil && frozen { return }
    frozen = ui.paused && trial == nil
    let now = CACurrentMediaTime()
    let tick = targetTime ?? now
    if !ui.paused && last > 0 { time += min(0.05, max(0, tick - last)) }
    last = tick
    var id = -1
    var age = -1.0
    var config = Block(load: ui.load, mode: ui.mode)
    var t = time
    if let tr = trial {
      if tr.epoch == nil { tr.epoch = tick + 1.4 }
      let elapsed = tick - tr.epoch!
      let period = tr.config.warm + tr.config.seconds
      id = max(0, Int(elapsed / period))
      if id >= tr.config.groups.count {
        finish(tr)
        return
      }
      age = elapsed - Double(id) * period - tr.config.warm
      config = tr.config.groups[id]
      t = age
      if id != tr.current {
        tr.current = id
        ui.trialStatus = "\(id+1)/\(tr.config.groups.count)"
        ui.mode = config.mode
        ui.load = config.load
      }
      if age >= 0 { tr.callbacks[id, default: 0] += 1 }
    }
    if current != id || previous?.load != config.load || previous?.mode != config.mode {
      current = id
      previous = config
      token += 1
      live = []
      ui.fps = "—"
      ui.info = ui.paused ? "Paused" : "Settling"
    }
    guard slots.wait(timeout: .now() + max(0,min(tolerance,2.0))/1000.0) == .success else {
      if age >= 0 { trial?.backpressure[id, default: 0] += 1 }
      return
    }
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
    if ui.cap != hz { ui.cap = hz }
    let size = CGSize(
      width: round(view.bounds.width * scale), height: round(view.bounds.height * scale))
    if size != view.drawableSize { view.drawableSize = size }
    let f = config.load.setting
    do {
      if frame?.f != f {
        stack = nil
        frame = nil
        frame = try Frame(e, f)
      }
      guard let frame else { throw LabError.resource }
      if stack?.fields.arrayLength != config.mode.count {
        stack = nil
        stack = try frame.stack(config.mode)
      }
      guard let stack, let (drawable,rp) = target(view)
      else {
        if age >= 0 { trial?.noDrawable[id, default: 0] += 1 }
        return
      }
      let c = try e.cmd()
      let p = Pose(t, focus: trial == nil ? ui.focus : nil)
      try frame.prepare(c, p)
      try frame.render(c, p, config.mode, stack)
      try e.displayFrame(c, rp, frame.out, nil, 0)
      let row = Event(
        id, config, Int(size.width), Int(size.height), hz,
        ProcessInfo.processInfo.thermalState.rawValue, stack.fields.allocatedSize, age, tick, now)
      if age >= 0 { trial?.events.append(row) }
      let key = token
      let run = trial
      c.addCompletedHandler { [slots] cmd in
        slots.signal()
        let a = cmd.gpuStartTime
        let b = cmd.gpuEndTime
        let success = cmd.status == .completed
        DispatchQueue.main.async {
          row.start = a
          row.end = b
          if !success { run?.errors += 1 }
        }
      }
      #if !targetEnvironment(simulator)
        drawable.addPresentedHandler { [weak self] d in
          let stamp = d.presentedTime
          DispatchQueue.main.async {
            row.presented = stamp
            guard let self, key == self.token, !self.ui.paused, stamp > 0 else { return }
            self.live.append(row)
            self.live.removeAll { $0.presented < stamp - 1 }
            guard stamp - self.latest > 0.25, let first = self.live.first,
              stamp - first.presented > 0.22
            else { return }
            self.latest = stamp
            let gpu = median(
              self.live.filter { $0.end > $0.start }.map { ($0.end - $0.start) * 1000 })
            self.ui.fps = fmt(Double(self.live.count - 1) / (stamp - first.presented), 1)
            self.ui.info = gpu.isFinite ? "GPU  \(fmt(gpu,2)) ms" : "GPU —"
          }
        }
      #endif
      c.present(drawable)
      c.commit()
      sent = true
    } catch {
      ui.error = String(describing: error)
      trial?.errors += 1
    }
  }
}
final class CanvasView: MTKView {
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
  #else
    // Drive MTKView explicitly on ProMotion so we have a target timestamp
    // for each animation sample, even if the drawing callback starts late.
    private var displayLink: CADisplayLink?
    var directLink: AnyObject?
    private var requested = 120
    override func didMoveToWindow() {
      super.didMoveToWindow()
      if #available(iOS 17, *) { (directLink as? CAMetalDisplayLink)?.invalidate() }
      directLink = nil
      displayLink?.invalidate()
      displayLink = nil
      guard window != nil else { return }
      isPaused = true
      if #available(iOS 17, *), let metal = layer as? CAMetalLayer,
        ["metal","direct"].contains(engine?.policy ?? "") {
        drawableSize = CGSize(width: round(bounds.width * window!.screen.scale), height: round(bounds.height * window!.screen.scale))
        let link = CAMetalDisplayLink(metalLayer: metal)
        link.preferredFrameLatency = 1
        link.preferredFrameRateRange = CAFrameRateRange(minimum:120,maximum:120,preferred:120)
        directLink = link
        link.delegate = self
        link.add(to:.main,forMode:.common)
        return
      }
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
  #endif
}
struct Surface {
  let ui: Screen

  @MainActor func make() -> CanvasView {
    let gpu = MTLCreateSystemDefaultDevice()
    let view = CanvasView(frame: .zero, device: gpu)
    view.autoResizeDrawable = false
    #if os(iOS)
    if ProcessInfo.processInfo.environment["PACE_POLICY"] == "double" {
      (view.layer as? CAMetalLayer)?.maximumDrawableCount = 2
    }
    #endif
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
      let renderer = try Renderer(gpu, ui)
      view.engine = renderer
      view.delegate = renderer
      view.setTarget(120)
    } catch {
      DispatchQueue.main.async {
        ui.error = "Level Lab requires a compatible Metal GPU. \(error)"
      }
    }
    return view
  }
  @MainActor func update(_ view: CanvasView) {
    view.engine?.frozen = false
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

#if os(iOS)
@available(iOS 17, *)
extension CanvasView: CAMetalDisplayLinkDelegate {
  func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
    engine?.offered = update.drawable
    engine?.targetTime = update.targetPresentationTimestamp
    engine?.draw(in: self)
    engine?.offered = nil
  }
}
#endif
