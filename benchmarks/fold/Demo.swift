#if os(iOS)
  import UIKit
  import MetalKit

  final class LabController: UIViewController, MTKViewDelegate {
    let gpu = Engine()
    lazy var canvas = MTKView(frame: .zero, device: gpu.device)
    var workspace: Rivals!
    var cachedSigma = 0.0
    var foldOperation, peerOperation: Workspace.Encode?
    var source, filtered, reference: MTLTexture!
    var time = 0.0, last = 0.0, sweepStart = 0.0
    var split: Float = 0.42
    var running = true
    let method = UISegmentedControl(items: ["Reveal", "Fold II", "Smol", "Compare"])
    let peer = UISegmentedControl(items: ["Smol", "Dual Kawase", "Fold I", "MPS"])
    let keys = ["smol", "dual", "fold", "mps"]
    let scene = UISegmentedControl(items: ["Tokyo", "Alps", "Test", "Layers"])
    #if PRIOR
      let variants = UISegmentedControl(items: [
        "Fold II • Clipped", "Fold II • Shared", "HyperBlur • Shared", "HyperBlur • Original",
      ])
      let variantsKeys = ["trimOver", "shared", "priorSharedOver", "prior"]
    #else
      let variants = UISegmentedControl(items: [
        "Fold II • Clipped", "Fold II • Shared", "Original",
      ])
      let variantsKeys = ["trimOver", "shared", "clear"]
    #endif
    var materials: Stack?
    var previewPlans = [String: Stack.Plan]()
    var radiusControls: UIStackView?
    var layersActive: Bool { scene.selectedSegmentIndex == 3 }
    let slider = UISlider()
    let sweep = UIButton(type: .system)
    let play = UIButton(type: .system)
    let label = UILabel(), detail = UILabel(), hint = UILabel()
    let mint = UIColor(red: 0.53, green: 0.98, blue: 0.82, alpha: 1)
    let frames = DispatchSemaphore(value: 3)
    var count = 0
    let smoke = CommandLine.arguments.contains("smoke")

    override var prefersStatusBarHidden: Bool { true }
    override func viewDidLoad() {
      super.viewDidLoad()
      view.backgroundColor = .black
      canvas.frame = view.bounds
      canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      canvas.framebufferOnly = false
      canvas.preferredFramesPerSecond = 120
      canvas.delegate = self
      view.addSubview(canvas)
      canvas.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
      let title = UILabel()
      title.text = "Fold Lab"
      title.font = .systemFont(ofSize: 24, weight: .bold)
      title.textColor = mint
      detail.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
      detail.textColor = .white
      hint.textColor = .white
      hint.font = .systemFont(ofSize: 14, weight: .medium)
      hint.textAlignment = .center
      label.font = .monospacedDigitSystemFont(ofSize: 18, weight: .semibold)
      label.textColor = .white
      label.widthAnchor.constraint(equalToConstant: 103).isActive = true
      for c in [method, scene, peer, variants] {
        c.selectedSegmentIndex = 0
        c.selectedSegmentTintColor = mint
        c.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .normal)
        c.setTitleTextAttributes([.foregroundColor: UIColor.black], for: .selected)
        c.backgroundColor = UIColor.white.withAlphaComponent(0.09)
      }
      scene.addTarget(self, action: #selector(updateHint), for: .valueChanged)
      variants.addTarget(self, action: #selector(updateHint), for: .valueChanged)
      method.addTarget(self, action: #selector(updateHint), for: .valueChanged)
      peer.addTarget(self, action: #selector(changePeer), for: .valueChanged)
      updateHint()
      slider.minimumValue = 12
      slider.maximumValue = 80
      slider.value = 32
      slider.tintColor = mint
      slider.addTarget(self, action: #selector(manual), for: .valueChanged)
      for b in [play, sweep] {
        b.tintColor = mint
        b.configuration = .tinted()
        b.configuration?.cornerStyle = .capsule
        b.configuration?.imagePadding = 6
      }
      sweep.setTitle("Sweep", for: .normal)
      sweep.setImage(UIImage(systemName: "waveform.path"), for: .normal)
      sweep.addTarget(self, action: #selector(toggleSweep), for: .touchUpInside)
      play.setImage(UIImage(systemName: "pause.fill"), for: .normal)
      play.accessibilityLabel = "Pause scene"
      play.addTarget(self, action: #selector(togglePlay), for: .touchUpInside)
      slider.accessibilityLabel = "Gaussian sigma in pixels"
      func line(_ items: [UIView], vertical: Bool = false) -> UIStackView {
        let s = UIStackView(arrangedSubviews: items)
        s.axis = vertical ? .vertical : .horizontal
        s.spacing = vertical ? 9 : 16
        s.alignment = vertical ? .fill : .center
        return s
      }
      func panel(_ content: UIStackView, top: Bool) {
        let shell = UIView()
        shell.backgroundColor = UIColor(red: 0.035, green: 0.055, blue: 0.095, alpha: 0.91)
        shell.layer.cornerCurve = .continuous
        shell.layer.cornerRadius = 24
        shell.layer.borderWidth = 1
        shell.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        view.addSubview(shell)
        shell.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        shell.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        let width = shell.widthAnchor.constraint(equalToConstant: 720)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
          width, shell.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32),
          shell.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
          top
            ? shell.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16)
            : shell.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
          content.leadingAnchor.constraint(equalTo: shell.leadingAnchor, constant: 19),
          content.trailingAnchor.constraint(equalTo: shell.trailingAnchor, constant: -19),
          content.topAnchor.constraint(equalTo: shell.topAnchor, constant: 15),
          content.bottomAnchor.constraint(equalTo: shell.bottomAnchor, constant: -15),
        ])
      }
      panel(
        line([line([title, UIView(), scene, play]), method, peer, variants], vertical: true),
        top: true)
      let controls = line([label, slider, sweep])
      radiusControls = controls
      panel(line([hint, controls, detail], vertical: true), top: false)
      detail.textAlignment = .center
      detail.text = "Preparing Metal"
      if CommandLine.arguments.contains("layers") { scene.selectedSegmentIndex = 3 }
      updateHint()
    }

    @objc func changePeer() {
      peerOperation = nil
      updateHint()
    }
    @objc func updateHint() {
      peer.isHidden = layersActive || method.selectedSegmentIndex < 2
      method.isHidden = layersActive
      variants.isHidden = !layersActive
      radiusControls?.isHidden = layersActive
      canvas.preferredFramesPerSecond = layersActive ? 60 : 120
      if layersActive {
        manual()
        hint.text = "Three moving panels     ·     σ 32, 48 and 72 px     ·     Shared background"
        return
      }
      let other = peer.titleForSegment(at: peer.selectedSegmentIndex)!
      method.setTitle(other, forSegmentAt: 2)
      hint.text =
        [
          "Original   /   Fold II     ·     Drag to reveal",
          "Fold II     ·     One scratch texture from σ 28",
          "\(other)     ·     Reference", "\(other)   /   Fold II     ·     Drag to compare",
        ][method.selectedSegmentIndex]
    }
    @objc func pan(_ g: UIPanGestureRecognizer) {
      split = min(0.98, max(0.02, Float(g.location(in: canvas).x / canvas.bounds.width)))
    }
    @objc func manual() {
      sweep.isSelected = false
      sweep.setTitle("Sweep", for: .normal)
    }
    @objc func toggleSweep() {
      if sweep.isSelected {
        manual()
        return
      }
      sweepStart = CACurrentMediaTime() - acos((46 - Double(slider.value)) / 34) * 2
      sweep.isSelected = true
      sweep.setTitle("Stop", for: .normal)
    }
    @objc func togglePlay() {
      running.toggle()
      play.setImage(UIImage(systemName: running ? "pause.fill" : "play.fill"), for: .normal)
      play.accessibilityLabel = running ? "Pause scene" : "Play scene"
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { workspace = nil }

    func draw(in view: MTKView) {
      guard frames.wait(timeout: .now()) == .success else { return }
      guard let drawable = view.currentDrawable, let cmd = gpu.queue.makeCommandBuffer() else {
        frames.signal()
        return
      }
      let dest = drawable.texture
      let w = dest.width
      let h = dest.height
      guard w >= 32, h >= 32 else {
        frames.signal()
        return
      }
      if workspace == nil || workspace.w != w || workspace.h != h {
        workspace = Rivals(gpu, w, h)
        materials = nil
        previewPlans.removeAll()
        cachedSigma = 0
        source = nil
        filtered = nil
        reference = nil
      }
      if smoke {
        // Exercise the actual drawable and every preview mode on hardware.
        method.selectedSegmentIndex = (count / 30) % 4
        scene.selectedSegmentIndex = (count / 40) % 3
        slider.value = 12 + 68 * Float(count % 30) / 29
        peer.selectedSegmentIndex = (count / 8) % 4
        if count >= 120 {
          scene.selectedSegmentIndex = 3
          variants.selectedSegmentIndex = ((count - 120) / 15) % variantsKeys.count
        }
        changePeer()
      }
      let now = CACurrentMediaTime()
      if running { time += min(0.05, now - last) }
      last = now
      if sweep.isSelected { slider.value = Float(46 - 34 * cos((now - sweepStart) / 2)) }
      let sigma = Double(slider.value)
      label.text = String(format: "σ %.1f px", sigma)
      let index = scene.selectedSegmentIndex
      let mode = method.selectedSegmentIndex
      if layersActive {
        if materials == nil { materials = Stack(gpu, w, h) }
        let key = variantsKeys[variants.selectedSegmentIndex]
        if previewPlans[key] == nil { previewPlans[key] = materials!.make(key) }
        materials!.draw(cmd, previewPlans[key]!, Int(time * 60), dest)
      } else {
        if source == nil { source = gpu.texture(w, h) }
        if (mode == 0 || mode == 3) && filtered == nil { filtered = gpu.texture(w, h) }
        if mode == 3 && reference == nil { reference = gpu.texture(w, h) }
        gpu.draw(
          cmd, source, "scene", SIMD4(Float(time), Float(index), 0, 0), first: gpu.photos[index % 2]
        )
        if sigma != cachedSigma {
          foldOperation = nil
          peerOperation = nil
          cachedSigma = sigma
        }
        if mode != 2 {
          if foldOperation == nil {
            foldOperation =
              sigma >= 28 && min(w, h) >= 40
              ? workspace.borrow.operation(sigma) : workspace.operation("balanced", sigma)
          }
          foldOperation!(cmd, source, mode == 1 ? dest : filtered)
        }
        if mode >= 2 {
          if peerOperation == nil {
            peerOperation = workspace.operation(keys[peer.selectedSegmentIndex], sigma)
          }
          peerOperation!(cmd, source, mode == 2 ? dest : reference)
        }
        if mode == 0 || mode == 3 {
          gpu.draw(
            cmd, dest, "present", SIMD4(split, 0, 0, 0), first: filtered,
            second: mode == 0 ? source : reference)
        }
      }
      count += 1
      let frame = count
      let report = count % 30 == 1
      let testing = smoke
      let variant = layersActive ? variantsKeys[variants.selectedSegmentIndex] : ""
      cmd.addCompletedHandler { [weak self, frames] c in
        frames.signal()
        if testing {
          precondition(c.status == .completed, "\(String(describing:c.error))")
          if frame > 120 && frame % 15 == 0 {
            print("layers,\(variant),\(frame),\(w),\(h)")
          } else if frame % 30 == 0 {
            print("preview,\(mode),\(frame),\(w),\(h)")
          }
          if frame == 180 {
            fflush(stdout)
            exit(0)
          }
        }
        if report {
          let ms = (c.gpuEndTime - c.gpuStartTime) * 1000
          DispatchQueue.main.async {
            self?.detail.text =
              c.status == .completed
              ? String(format: "%d × %d    ·    %.2f ms GPU including scene", w, h, ms)
              : "Metal rendering failed"
          }
        }
      }
      cmd.present(drawable)
      cmd.commit()
    }
  }
#endif
