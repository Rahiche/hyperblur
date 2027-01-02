import Foundation
import HyperBlurMetal
import MetalKit

final class Renderer: NSObject, MTKViewDelegate {
  private let device: MTLDevice
  private let commands: MTLCommandQueue
  private let filter: HyperBlur
  private let track: Track
  private let input: MTLTexture
  private let inflight = DispatchSemaphore(value: 3)
  private var stack: FocusStack
  private var apple = false
  private var field = Field()
  private var drag: SIMD2<Float>?
  private var viewport = SIMD2<Float>(1, 1)
  private var lastSize = CGSize.zero
  private var animation = 0.0
  private var start: Double?
  private var panel = 0
  private var frame = 0
  var targetTime: Double?
  private var trial: Trial?
  private var results: [Stats]?
  private var recent = [Sample]()
  private var hud: MTLTexture?
  private let worker = DispatchQueue(label: "org.hyperblur.stress.hud", qos: .userInitiated)
  private var drawing = false
  private var update = 0.0
  private var completed = false

  init(device: MTLDevice) throws {
    self.device = device
    guard let commands = device.makeCommandQueue(), let lib = device.makeDefaultLibrary(),
      let input = device.makeTexture(descriptor: FocusStack.descriptor())
    else { throw HyperBlurError.allocation }
    self.commands = commands
    self.input = input
    filter = try HyperBlur(device: device)
    track = try Track(device: device, library: lib)
    var initial = FocusStack.initial
    #if os(iOS)
      if #available(iOS 17, *), device.supportsFamily(.apple9),
        UIScreen.main.maximumFramesPerSecond >= 120 {
        initial = 20
      }
    #endif
    stack = try FocusStack(device: device, filter: filter, levels: initial)
    super.init()
    #if os(macOS)
      let env = ProcessInfo.processInfo.environment
      if let path = env["GLASS_FRAMES"] {
        let levels = (env["STRESS_LEVELS"] ?? String(FocusStack.initial)).split(separator: ",")
          .compactMap { Int($0) }.filter { (1...FocusStack.limit).contains($0) }
        guard !levels.isEmpty, !FileManager.default.fileExists(atPath: path)
        else { throw CocoaError(.fileWriteFileExists) }
        let warmup = Double(env["STRESS_WARMUP"] ?? "") ?? 0.65
        let seconds = Double(env["STRESS_SECONDS"] ?? "") ?? 1.9
        trial = Trial(
          levels: levels, file: URL(fileURLWithPath: path),
          warmup: max(0.25, warmup), seconds: max(0.5, seconds))
      }
    #endif
  }

  #if HARBOR_GAME_LOOP && os(iOS)
    func startGameLoop() {
      guard trial == nil, !completed else { return }
      do {
        let docs = try FileManager.default.url(
          for: .documentDirectory, in: .userDomainMask,
          appropriateFor: nil, create: true)
        let out = docs.appendingPathComponent("GameLoopResults", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        trial = Trial(levels: [20,18,16,20], file: out.appendingPathComponent("frames.csv"),
                      warmup: 0.75, seconds: 3)
      } catch { print("Cannot create game loop folder: \(error)") }
    }
  #endif

  private func finish(_ session: Trial) {
    if let file = session.file {
      completed = true
      do {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try session.write(to: temp)
        try FileManager.default.moveItem(at: temp, to: file)
        print("Saved \(session.rows.count) frame measurements")
      } catch { print("Could not save frame measurements: \(error)") }
      #if os(macOS)
        NSApp.terminate(nil)
      #elseif HARBOR_GAME_LOOP
        UIApplication.shared.open(URL(string: "firebase-game-loop-complete://")!)
      #endif
    } else {
      results = session.results()
      trial = nil
      start = nil
      reset()
    }
  }

  private func reset() {
    recent.removeAll(keepingCapacity: true)
    update = 0
  }

  private func setLevels(_ value: Int) throws {
    let levels = min(FocusStack.limit, max(1, value))
    guard stack.levels != levels else { return }
    stack = try FocusStack(device: device, filter: filter, levels: levels)
    results = nil
    reset()
  }

  func down(_ point: CGPoint, size: CGSize) {
    guard trial?.file == nil else { return }
    let hit = Instruments(size: size).hit(point)
    if trial != nil {
      if hit == .compare {
        trial = nil
        start = nil
        reset()
      }
      return
    }
    if let hit {
      do {
        switch hit {
        case .hyper, .apple:
          apple = hit == .apple
          reset()
        case .plus, .minus:
          try setLevels(stack.levels + (hit == .plus ? 1 : -1))
        case .preset:
          #if os(macOS)
            let presets = [54, 52, 46, 40, 36, 24, 12, 1]
          #else
            let presets = [20, 18, 16, 12, 8, 5, 1]
          #endif
          try setLevels(presets.first(where: { $0 < stack.levels }) ?? presets[0])
        case .compare:
          results = nil
          trial = Trial(levels: [stack.levels], seconds: 3)
        }
      } catch { print("Cannot allocate levels: \(error)") }
      return
    }
    let p = SIMD2(Float(point.x / size.width), Float(point.y / size.height))
    field.begin(p, time: animation, size: viewport)
    drag = p
    results = nil
  }

  func move(_ point: CGPoint, size: CGSize) {
    if drag != nil { drag = SIMD2(Float(point.x / size.width), Float(point.y / size.height)) }
  }
  func up() {
    if let drag { field.drag(drag, time: animation) }
    drag = nil
    field.end()
  }

  private func instruments(_ now: Double, _ size: CGSize, _ physical: CGSize) {
    guard now >= update, !drawing else { return }
    update = now + 0.20
    var stats = Stats()
    stats.append(recent)
    let state = DisplayState(
      apple: apple, levels: stack.levels, target: min(120, panel),
      stats: stats, status: trial?.status, automated: trial?.file != nil, results: results,
      bubbles: field.drops.count)
    if hud == nil {
      hud = Instruments(size: size).draw(device, physical, state)
    } else {
      drawing = true
      worker.async { [weak self, device] in
        let image = autoreleasepool { Instruments(size: size).draw(device, physical, state) }
        DispatchQueue.main.async {
          guard let self else { return }
          self.drawing = false
          if self.update != 0, let image { self.hud = image }
        }
      }
    }
  }

  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { update = 0 }

  func draw(in view: MTKView) {
    let logical = view.bounds.size
    guard !completed, logical.width > 1, logical.height > 1,
      inflight.wait(timeout: .now()) == .success
    else { return }
    var submitted = false
    defer { if !submitted { inflight.signal() } }
    let now = CACurrentMediaTime()
    let tick = targetTime ?? now
    #if os(macOS)
      let currentPanel = view.window?.screen?.maximumFramesPerSecond ?? 60
    #else
      let currentPanel = view.window?.screen.maximumFramesPerSecond ?? 60
    #endif
    if panel != currentPanel || lastSize != logical {
      panel = currentPanel
      lastSize = logical
      reset()
      results = nil
    }
    let scale = min(2, 1920 / max(logical.width, logical.height))
    let physical = CGSize(
      width: round(logical.width * scale), height: round(logical.height * scale))
    if view.drawableSize != physical { view.drawableSize = physical }
    viewport = SIMD2(Float(physical.width), Float(physical.height))

    do {
      if start == nil { start = tick }
      var elapsed = tick - start!
      if let trial {
        if let phase = trial.advance(now) {
          try setLevels(phase.levels)
          apple = phase.apple
          field = Field()
          drag = nil
          reset()
        }
        if trial.draining {
          if trial.finished { finish(trial) }
          return
        }
        elapsed = trial.elapsed
      }
      // Wall clock motion and the same seeded droplet positions in every
      // block. All phases begin with a silent warm-up before sampling.
      let scene = elapsed + 6
      animation = scene * 6.4
      if let drag { field.drag(drag, time: animation) }
      guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
        let command = commands.makeCommandBuffer()
      else { return }
      instruments(now, logical, physical)
      guard let hud else { throw HyperBlurError.allocation }
      try track.generate(input, on: command, at: scene * 2)
      try stack.encode(command, from: input, apple: apple)
      try track.compose(
        pass, on: command, source: input, output: stack.layers, hud: hud,
        drops: field.layout(animation, viewport))
      frame += 1
      let row = Sample(
        frame: frame, block: trial?.index ?? 0, levels: stack.levels, panel: panel,
        size: physical, apple: apple, elapsed: elapsed, target: tick)
      if elapsed >= 0 {
        trial?.rows.append(row)
        recent.append(row)
        while let first = recent.first, first.target < tick - 2 { recent.removeFirst() }
      }

      command.addCompletedHandler { [inflight] buffer in
        inflight.signal()
        guard buffer.status == .completed else {
          print("GPU failure: \(String(describing: buffer.error))")
          return
        }
        #if !targetEnvironment(simulator)
          let ms = (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
          if ms > 0 { DispatchQueue.main.async { row.gpu = ms } }
        #endif
      }
      #if !targetEnvironment(simulator)
        drawable.addPresentedHandler { drawable in
          let stamp = drawable.presentedTime
          DispatchQueue.main.async { row.presented = stamp }
        }
      #endif
      command.present(drawable)
      command.commit()
      submitted = true
    } catch { print("Error during frame: \(error)") }
  }
}
