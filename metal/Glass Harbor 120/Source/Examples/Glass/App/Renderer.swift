import AVFoundation
import HyperBlurMetal
import MetalKit
import MetalPerformanceShaders

final class Renderer: NSObject, MTKViewDelegate {
  private let device: MTLDevice
  private let commands: MTLCommandQueue
  private let track: Track
  private let filter: HyperBlur
  private let cache: CVMetalTextureCache
  private var input: MTLTexture?
  private var output: MTLTexture?
  private var plan: HyperBlur.Plan?
  private var apple: MPSImageGaussianBlur?
  private var movie: Movie?
  private var isTrack = true
  private var animation = 0.0
  private var clock = 0.0
  private var speed = 1.0
  private var panel = 0
  private(set) var rate = 120
  private var cadence = Cadence()
  private var rateEpoch = 0
  private var frameNumber = 0
  var targetTime: Double?
  var pace: ((Int) -> Void)?
  #if HARBOR_REFRESH_PROBE || os(macOS)
    private var test: FrameTest?
  #endif
  private var requested: Film?
  private var visible: Film?
  private var waitingForMovie = true
  private let meter = Meter()
  private let inflight = DispatchSemaphore(value: 3)
  private var field = Field()
  private var turn = SIMD4<Float>(1, 0, 0, 1)
  private var mode = Mode.hyper
  private var strength = 32
  private var playing = true
  private var dirty = true
  // CPU font rasterization and uploading a fresh overlay can take longer
  // than a ProMotion frame. Keep the last valid texture until the serial
  // worker has finished. No drawable, in-flight texture or meter crosses
  // to this queue. Only a value snapshot and the shared Metal device do.
  private let instruments = DispatchQueue(label: "Glass.instruments", qos: .userInitiated)
  private var drawingHUD = false
  private var hud: MTLTexture?
  private var update = 0.0
  private var time = 0.0
  private var last = 0.0
  private var info: String?
  private var cursor: SIMD2<Float>?
  private var viewport = SIMD2<Float>(1, 1)
  private var currentLoop = -1
  var openFile: (() -> Void)?
  #if os(macOS) || HARBOR_GAME_LOOP
    private var recording: Recording?
    private var stage = 0
    private var dragStart = SIMD2<Float>.zero
  #endif

  init(device: MTLDevice, url: URL) throws {
    self.device = device
    filter = try HyperBlur(device: device)
    guard let lib = device.makeDefaultLibrary(), let queue = device.makeCommandQueue() else {
      throw CocoaError(.featureUnsupported)
    }
    track = try Track(device: device, library: lib)
    commands = queue
    var cache: CVMetalTextureCache?
    guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache
    else { throw CocoaError(.featureUnsupported) }
    self.cache = cache
    super.init()
    #if os(macOS)
      if let path = ProcessInfo.processInfo.environment["GLASS_RECORD"] {
        recording = try Recording(url: URL(fileURLWithPath: path))
        mode = .mps
        load(url)
        rate = 60
      } else if let file = ProcessInfo.processInfo.environment["GLASS_FRAMES"] {
        test = FrameTest(url: URL(fileURLWithPath: file))
      }
    #endif
  }
  deinit { movie?.stop() }

  #if HARBOR_GAME_LOOP && os(iOS)
    // Only the dedicated Test Lab build handles a Game Loop launch.
    func startGameLoop() {
      guard recording == nil else { return }
      do {
        let documents = try FileManager.default.url(
          for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let results = documents.appendingPathComponent("GameLoopResults", isDirectory: true)
        try FileManager.default.createDirectory(at: results, withIntermediateDirectories: true)
        #if HARBOR_REFRESH_PROBE
          guard test == nil else { return }
          test = FrameTest(url: results.appendingPathComponent("frames.csv"))
        #else
          setRate(60)
          // Test Lab can read results while AVAssetWriter is updating the movie header.
          // Expose only the final file by moving it into GameLoopResults after close.
          let temporary = documents.appendingPathComponent(UUID().uuidString + ".mp4")
          let capture = try Recording(url: temporary)
          capture.results = results
          recording = capture
          select(.mps)
          time = 0
          load(Film.sintel.url)
        #endif
      } catch { info = "Capture unavailable" }
    }
  #endif

  private func setRate(_ new: Int) {
    rate = new
    cadence = Cadence()
    rateEpoch += 1
    meter.reset()
    dirty = true
    pace?(rate)
    update = 0
  }

  private func startTrack() {
    movie?.stop()
    movie = nil
    isTrack = true
    waitingForMovie = true
    visible = nil
    requested = nil
    info = nil
    playing = true
    speed = 1.0
    meter.reset()
    dirty = true
    update = 0
  }

  func load(_ url: URL) {
    movie?.stop()
    isTrack = false
    speed = 1.0
    movie = Movie(url)
    requested = Film.source(url)
    waitingForMovie = true
    currentLoop = -1
    info = nil
    playing = true
    meter.reset()
    update = 0
  }

  private func select(_ new: Mode) {
    mode = new
    meter.reset(keepResult: true)
    dirty = true
    update = 0
  }

  private func activate(_ control: Control) {
    switch control {
    case .apple: select(.mps)
    case .hyper: select(.hyper)
    case .open: openFile?()
    case .film:
      if requested == .cosmos { startTrack() } else { load((requested?.next ?? .sintel).url) }
    case .previous:
      if requested == .sintel {
        startTrack()
      } else if isTrack {
        load(Film.cosmos.url)
      } else {
        load(Film.sintel.url)
      }
    case .speed:
      speed = speed == 1 ? 2 : speed == 2 ? 0.5 : 1
      playing = true
    case .hz30: setRate(30)
    case .hz60: setRate(60)
    case .hz120: setRate(120)
    case .play:
      if meter.testing { select(mode) }
      playing.toggle()
    case .count:
      let n = field.drops.count
      field.reset(n < 24 ? 24 : n < 60 ? 60 : n < 100 ? 100 : 12, time: playing ? animation : nil)
    case .strength:
      strength = strength == 16 ? 32 : strength == 32 ? 64 : 16
      meter.reset()
      plan = nil
      dirty = true
    case .compare:
      #if targetEnvironment(simulator)
        info = "A/B needs a device"
      #else
        if meter.testing {
          select(mode)
        } else if !waitingForMovie && input != nil && movie?.error == nil {
          info = nil
          playing = true
          meter.start()
        }
      #endif
    }
    update = 0
  }

  func down(_ point: CGPoint, size: CGSize) {
    if let action = Instruments(size: size).hit(point) {
      activate(action)
      return
    }
    let p = SIMD2<Float>(Float(point.x / size.width), Float(point.y / size.height))
    field.begin(p, time: animation, size: viewport, animate: playing)
    cursor = p
    update = 0
  }
  func move(_ point: CGPoint, size: CGSize) {
    guard cursor != nil else { return }
    cursor = SIMD2<Float>(Float(point.x / size.width), Float(point.y / size.height))
  }
  func up() {
    // Do not lose the last drag event if it arrived between two draws.
    if let cursor { field.drag(cursor, time: animation) }
    field.end()
    cursor = nil
  }

  private func allocate(_ w: Int, _ h: Int) throws {
    if input?.width != w || input?.height != h {
      let d = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
      d.storageMode = .private
      d.usage = [.shaderRead, .shaderWrite]
      guard let a = device.makeTexture(descriptor: d), let b = device.makeTexture(descriptor: d)
      else { throw HyperBlurError.allocation }
      input = a
      output = b
      plan = nil
      meter.reset()
    }
  }

  private func runTrack() throws {
    try allocate(Track.width, Track.height)
    guard let input, let command = commands.makeCommandBuffer() else {
      throw HyperBlurError.encoder
    }
    command.label = "Light Run • scene"
    try track.generate(input, on: command, at: clock)
    command.commit()
    turn = SIMD4(1, 0, 0, 1)
    waitingForMovie = false
    dirty = true
  }

  private func accept(_ frame: Movie.Frame) throws {
    let buf = frame.pixel
    let w = CVPixelBufferGetWidth(buf)
    let h = CVPixelBufferGetHeight(buf)
    var wrapped: CVMetalTexture?
    guard
      CVMetalTextureCacheCreateTextureFromImage(
        nil, cache, buf, nil, .bgra8Unorm, w, h, 0, &wrapped) == kCVReturnSuccess,
      let wrapped, let decoded = CVMetalTextureGetTexture(wrapped)
    else { throw CocoaError(.fileReadCorruptFile) }
    try allocate(w, h)
    guard let input, let transfer = commands.makeCommandBuffer(),
      let copy = transfer.makeBlitCommandEncoder()
    else { throw HyperBlurError.encoder }
    transfer.label = "Decoded frame upload"
    copy.copy(from: decoded, to: input)
    copy.endEncoding()
    transfer.addCompletedHandler { _ in withExtendedLifetime((buf, wrapped)) {} }
    transfer.commit()
    if waitingForMovie {
      // Keep the last good image and its credit until the new movie is ready.
      visible = requested
      waitingForMovie = false
      meter.reset()
      update = 0
    }
    turn = frame.turn
    dirty = true
    if currentLoop != frame.loop {
      currentLoop = frame.loop
      print("Movie \(w)x\(h), loop \(currentLoop)")
    }
  }

  private func blurFrame(_ source: MTLTexture, _ target: MTLTexture) throws {
    if plan == nil {
      plan = try filter.plan(width: source.width, height: source.height, strength: Float(strength))
      apple = MPSImageGaussianBlur(device: device, sigma: Float(strength))
      apple?.edgeMode = .clamp
    }
    guard let buffer = commands.makeCommandBuffer(), let plan, let apple else {
      throw HyperBlurError.encoder
    }
    let (selected, pair) = meter.next(mode)
    buffer.label = selected.title
    if selected == .hyper {
      try plan.encode(buffer, from: source, to: target)
    } else {
      apple.encode(commandBuffer: buffer, sourceTexture: source, destinationTexture: target)
    }
    #if !targetEnvironment(simulator)
      let epoch = meter.epoch
      buffer.addCompletedHandler { [weak self] completed in
        let ok = completed.status == .completed
        let ms = (completed.gpuEndTime - completed.gpuStartTime) * 1000
        DispatchQueue.main.async {
          guard let self, epoch == self.meter.epoch else { return }
          guard ok, ms.isFinite, ms > 0 else {
            self.info = ok ? "Timing unavailable" : "GPU command failed"
            if self.meter.testing { self.select(self.mode) }
            return
          }
          #if os(macOS) || HARBOR_GAME_LOOP
            if let pair, let film = self.visible, let texture = self.input {
              self.recording?.log(
                film, source: texture, strength: self.strength,
                pair: pair, mode: selected, ms: ms)
            }
          #endif
          if self.meter.add(Reading(epoch: epoch, mode: selected, pair: pair, ms: ms)),
            let result = self.meter.result
          {
            self.dirty = true
            self.update = 0
            print("60 matched pairs, Apple \(result.apple) ms, HyperBlur \(result.hyper) ms")
          }
        }
      }
    #endif
    buffer.commit()
    dirty = false
  }

  #if os(macOS) || HARBOR_GAME_LOOP
    // Direct the real controls for a reproducible continuous take. Every
    // visible number still comes from the live GPU and frame completion callbacks.
    private func demonstration(_ t: Double) {
      if t >= 2.6 && stage == 0 {
        activate(.hyper)
        stage = 1
      }
      if t >= 4.9 && stage == 1 {
        activate(.compare)
        stage = 2
      }
      if t >= 8.5 && stage == 2 && !meter.testing {
        let center = field.layout(animation, viewport)[0].xy / viewport
        field.begin(center, time: animation, size: viewport)
        dragStart = center
        stage = 3
      }
      if stage == 3 {
        let u = Float(min(1, max(0, (t - 8.5) / 1.8)))
        let ease = u * u * (3 - 2 * u)
        let target = SIMD2<Float>(0.295, 0.625)
        cursor = dragStart + (target - dragStart) * ease - SIMD2<Float>(0, 0.115 * sin(u * .pi))
        if u >= 1 {
          up()
          stage = 4
        }
      }
      if t >= 11.3 && stage == 4 {
        activate(.film)
        stage = 5
      }
      if t >= 12.6 && stage == 5 && visible == .cosmos && !waitingForMovie {
        activate(.compare)
        stage = 6
      }
      if t >= 16.4 && stage == 6 && !meter.testing {
        activate(.count)
        stage = 7
      }
      if t >= 17.4 && stage == 7 {
        activate(.count)
        stage = 8
      }
    }
  #endif

  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { update = 0 }

  func draw(in view: MTKView) {
    guard view.bounds.width > 1, view.bounds.height > 1,
      inflight.wait(timeout: .now()) == .success
    else { return }
    var submitted = false
    defer { if !submitted { inflight.signal() } }
    let now = CACurrentMediaTime()
    let timestamp = targetTime ?? now
    let delta = last == 0 ? 0 : min(0.1, max(0, timestamp - last))
    last = timestamp
    #if os(macOS)
      let currentPanel = view.window?.screen?.maximumFramesPerSecond ?? 0
    #else
      let currentPanel = view.window?.screen.maximumFramesPerSecond ?? 0
    #endif
    if currentPanel != panel {
      panel = currentPanel
      cadence = Cadence()
      rateEpoch += 1
      update = 0
    }
    frameNumber += 1
    #if HARBOR_REFRESH_PROBE || os(macOS)
      if let test {
        if let phase = test.advance(now) {
          setRate(phase.fps)
          select(phase.mps ? .mps : .hyper)
          field = Field()
          if phase.count != 24 { field.reset(phase.count) }
          clock = 0
          animation = 0
        }
        if test.needsSave(now) {
          do { try test.save() } catch { print("Failed to save frame test: \(error)") }
          #if os(macOS)
            NSApp.terminate(nil)
          #else
            UIApplication.shared.open(URL(string: "firebase-game-loop-complete://")!)
          #endif
        }
      }
      let sample = test?.sample(
        at: now, target: timestamp, panel: panel, size: view.drawableSize, frame: frameNumber)
    #endif
    if playing && input != nil {
      time += delta
      clock += delta * speed
      animation += delta * speed * (isTrack ? 3.2 : 1)
    }
    var logical = view.bounds.size
    var physical = CGSize(width: round(logical.width * 2), height: round(logical.height * 2))
    let factor = min(1, 1920 / max(physical.width, physical.height))
    physical = CGSize(
      width: round(physical.width * factor), height: round(physical.height * factor))
    #if os(macOS) || HARBOR_GAME_LOOP
      var shot: Double?
      if let recording {
        logical = CGSize(width: 1152, height: 648)
        physical = Recording.size
        if time > 1.5 {
          shot = recording.elapsed(now)
          demonstration(shot!)
        }
      }
    #endif
    if view.drawableSize != physical {
      view.drawableSize = physical
      update = 0
    }
    viewport = SIMD2(Float(physical.width), Float(physical.height))
    if let cursor { field.drag(cursor, time: animation) }
    if meter.timedOut {
      select(mode)
      info = "Comparison timed out"
    }
    do {
      if (playing || waitingForMovie) && meter.wantsFrame && !meter.awaitingResults {
        if isTrack {
          try runTrack()
        } else if let frame = movie?.take(at: clock) {
          try accept(frame)
        }
      }
      guard let input, let output else { return }
      if !waitingForMovie && !meter.awaitingResults
        && (dirty || (meter.testing && !meter.wantsFrame))
      {
        try blurFrame(input, output)
      }
      guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
        let command = commands.makeCommandBuffer()
      else { return }
      if now >= update && !drawingHUD {
        update = now + 0.18
        let state = DisplayState(
          mode: mode, film: visible, count: field.drops.count, strength: strength, playing: playing,
          resolution: "\(input.width)×\(input.height)", message: movie?.error ?? info,
          isTrack: isTrack, rate: rate, maximum: panel, cadence: cadence, speed: speed)
        let snapshot = MeterSnapshot(meter)
        if hud == nil {
          hud = Instruments(size: logical).draw(device, physical, state, snapshot)
        } else {
          drawingHUD = true
          instruments.async { [weak self, device, logical, physical] in
            let texture = autoreleasepool {
              Instruments(size: logical).draw(device, physical, state, snapshot)
            }
            DispatchQueue.main.async { [weak self] in
              guard let self else { return }
              self.drawingHUD = false
              if self.update != 0, let texture { self.hud = texture }
            }
          }
        }
      }
      guard let hud else { return }
      command.label = "Glass, controls and presentation"
      try track.compose(
        pass, on: command, source: input, output: output, hud: hud,
        drops: field.layout(animation, viewport), turn: turn)
      #if os(macOS) || HARBOR_GAME_LOOP
        if let recording, let shot {
          if shot < 20.5 {
            recording.copy(drawable.texture, into: command, time: shot, cache: cache)
          } else {
            recording.finish(after: command)
          }
        }
      #endif
      // Count completed composites from completion callbacks. This remains
      // available even when the window server withholds display timestamps.
      command.addCompletedHandler { [weak self, inflight] completed in
        inflight.signal()
        guard completed.status == .completed else { return }
        let at = CACurrentMediaTime()
        DispatchQueue.main.async { self?.meter.renderCompleted(at) }
      }
      #if !targetEnvironment(simulator)
        let epoch = rateEpoch
        drawable.addPresentedHandler { [weak self] item in
          let presented = item.presentedTime
          DispatchQueue.main.async {
            guard let self else { return }
            if self.rateEpoch == epoch { self.cadence.present(presented) }
            #if HARBOR_REFRESH_PROBE || os(macOS)
              if let sample { self.test?.samples.append((sample, presented)) }
            #endif
          }
        }
      #endif
      command.present(drawable)
      command.commit()
      submitted = true
    } catch {
      info = "Render failed"
      print(error)
    }
  }
}
