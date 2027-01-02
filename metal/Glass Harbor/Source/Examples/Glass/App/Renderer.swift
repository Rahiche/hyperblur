import AVFoundation
import HyperBlurMetal
import MetalKit
import MetalPerformanceShaders

private struct Viewport {
  var size: SIMD2<Float>
  var crop: SIMD2<Float>
  var turn: SIMD4<Float>
}

final class Renderer: NSObject, MTKViewDelegate {
  private let device: MTLDevice
  private let commands: MTLCommandQueue
  private let pipeline: MTLRenderPipelineState
  private let filter: HyperBlur
  private let cache: CVMetalTextureCache
  private var input: MTLTexture?
  private var output: MTLTexture?
  private var plan: HyperBlur.Plan?
  private var apple: MPSImageGaussianBlur?
  private var movie: Movie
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
    let desc = MTLRenderPipelineDescriptor()
    guard let lib = device.makeDefaultLibrary(), let queue = device.makeCommandQueue() else {
      throw CocoaError(.featureUnsupported)
    }
    desc.vertexFunction = lib.makeFunction(name: "glassVertex")
    desc.fragmentFunction = lib.makeFunction(name: "glassFragment")
    desc.colorAttachments[0].pixelFormat = .bgra8Unorm
    pipeline = try device.makeRenderPipelineState(descriptor: desc)
    commands = queue
    var cache: CVMetalTextureCache?
    guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache
    else { throw CocoaError(.featureUnsupported) }
    self.cache = cache
    movie = Movie(url)
    requested = Film.source(url)
    super.init()
    #if os(macOS)
      if let path = ProcessInfo.processInfo.environment["GLASS_RECORD"] {
        recording = try Recording(url: URL(fileURLWithPath: path))
        mode = .mps
      }
    #endif
  }
  deinit { movie.stop() }

  #if HARBOR_GAME_LOOP && os(iOS)
    // Only the dedicated Test Lab build handles a Game Loop launch.
    func startGameLoop() {
      guard recording == nil else { return }
      do {
        let documents = try FileManager.default.url(
          for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let results = documents.appendingPathComponent("GameLoopResults", isDirectory: true)
        try FileManager.default.createDirectory(at: results, withIntermediateDirectories: true)
        // Test Lab can read results while AVAssetWriter is updating the movie header.
        // Expose only the final file by moving it into GameLoopResults after close.
        let temporary = documents.appendingPathComponent(UUID().uuidString + ".mp4")
        let capture = try Recording(url: temporary)
        capture.results = results
        recording = capture
        select(.mps)
        time = 0
        load(Film.sintel.url)
      } catch { info = "Capture unavailable" }
    }
  #endif

  func load(_ url: URL) {
    movie.stop()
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
    case .film: load((requested?.next ?? .sintel).url)
    case .play:
      if meter.testing { select(mode) }
      playing.toggle()
    case .count:
      let n = field.drops.count
      field.reset(n < 24 ? 24 : n < 60 ? 60 : n < 100 ? 100 : 12, time: playing ? time : nil)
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
        } else if !waitingForMovie && input != nil && movie.error == nil {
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
    field.begin(p, time: time, size: viewport, animate: playing)
    cursor = p
    update = 0
  }
  func move(_ point: CGPoint, size: CGSize) {
    guard cursor != nil else { return }
    cursor = SIMD2<Float>(Float(point.x / size.width), Float(point.y / size.height))
  }
  func up() {
    // Do not lose the last drag event if it arrived between two draws.
    if let cursor { field.drag(cursor, time: time) }
    field.end()
    cursor = nil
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
        let center = field.layout(time, viewport)[0].xy / viewport
        field.begin(center, time: time, size: viewport)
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
    let delta = last == 0 ? 0 : min(0.1, now - last)
    last = now
    if playing && input != nil { time += delta }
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
    if let cursor { field.drag(cursor, time: time) }
    if meter.timedOut {
      select(mode)
      info = "Comparison timed out"
    }
    do {
      if (playing || waitingForMovie) && meter.wantsFrame && !meter.awaitingResults,
        let frame = movie.take(at: time)
      {
        try accept(frame)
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
      let w = Float(input.width)
      let h = Float(input.height)
      let ratio = abs(turn.x) < 0.5 ? h / w : w / h
      let display = viewport.x / viewport.y
      let crop = SIMD2(min(1, display / ratio), min(1, ratio / display))
      var params = Viewport(size: viewport, crop: crop, turn: turn)
      if now >= update || hud == nil {
        update = now + 0.18
        let state = DisplayState(
          mode: mode, film: visible, count: field.drops.count, strength: strength, playing: playing,
          resolution: "\(input.width)×\(input.height)", message: movie.error ?? info)
        hud = Instruments(size: logical).draw(device, physical, state, meter)
      }
      guard let hud else { return }
      let drops = field.layout(time, viewport)
      let bins = Field.tiles(drops, viewport)
      guard
        let tiles = device.makeBuffer(bytes: bins, length: bins.count, options: .storageModeShared),
        let encoder = command.makeRenderCommandEncoder(descriptor: pass)
      else { return }
      command.label = "Glass, controls and presentation"
      encoder.setRenderPipelineState(pipeline)
      encoder.setFragmentBytes(&params, length: MemoryLayout<Viewport>.stride, index: 0)
      drops.withUnsafeBytes {
        encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1)
      }
      encoder.setFragmentBuffer(tiles, offset: 0, index: 2)
      encoder.setFragmentTexture(input, index: 0)
      encoder.setFragmentTexture(output, index: 1)
      encoder.setFragmentTexture(hud, index: 2)
      encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      encoder.endEncoding()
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
      command.present(drawable)
      command.commit()
      submitted = true
    } catch {
      info = "Render failed"
      print(error)
    }
  }
}
