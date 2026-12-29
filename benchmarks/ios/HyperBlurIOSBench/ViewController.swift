import UIKit
import MetalKit

final class ViewController: UIViewController, MTKViewDelegate {
    private var mtkView: MTKView!
    private var engine: HyperBlurIOSEngine!

    private let headerContainer = UIView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    private let scoreboardContainer = UIView()
    private let benchSummaryLabel = UILabel()

    private var hasStartedBenchmark = false
    private var benchmarkRunning = false
    private var initialFramesRendered = 0
    private var lastFrameTimestamp: CFTimeInterval = 0
    private var fpsCounter: Int = 0
    private var fpsAccumTime: CFTimeInterval = 0
    private var currentFps: Double = 60.0

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        engine = HyperBlurIOSEngine()

        mtkView = MTKView(frame: view.bounds, device: engine.device)
        mtkView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.framebufferOnly = false // Required for direct compute shader write
        mtkView.preferredFramesPerSecond = 120
        mtkView.isPaused = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.delegate = self
        view.addSubview(mtkView)

        setupOverlayUI()
    }

    private func setupOverlayUI() {
        // Top translucent status bar
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.backgroundColor = UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 0.72)
        headerContainer.layer.cornerRadius = 16
        headerContainer.layer.borderWidth = 1.0
        headerContainer.layer.borderColor = UIColor(white: 1.0, alpha: 0.22).cgColor
        view.addSubview(headerContainer)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "HyperBlur • Live Liquid Glass (T-BN-RC4 ZC)"
        titleLabel.font = UIFont.systemFont(ofSize: 14, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.75

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.text = "\(engine.device.name) • Preparing GPU Benchmark..."
        subtitleLabel.font = UIFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        subtitleLabel.textColor = UIColor(red: 0.45, green: 0.92, blue: 1.0, alpha: 1.0)
        subtitleLabel.textAlignment = .center
        subtitleLabel.adjustsFontSizeToFitWidth = true
        subtitleLabel.minimumScaleFactor = 0.75

        headerContainer.addSubview(titleLabel)
        headerContainer.addSubview(subtitleLabel)

        // Bottom translucent benchmark scoreboard
        scoreboardContainer.translatesAutoresizingMaskIntoConstraints = false
        scoreboardContainer.backgroundColor = UIColor(red: 0.03, green: 0.05, blue: 0.09, alpha: 0.82)
        scoreboardContainer.layer.cornerRadius = 16
        scoreboardContainer.layer.borderWidth = 1.0
        scoreboardContainer.layer.borderColor = UIColor(white: 1.0, alpha: 0.20).cgColor
        view.addSubview(scoreboardContainer)

        benchSummaryLabel.translatesAutoresizingMaskIntoConstraints = false
        benchSummaryLabel.accessibilityIdentifier = "benchSummaryLabel"
        benchSummaryLabel.isAccessibilityElement = true
        benchSummaryLabel.numberOfLines = 0
        benchSummaryLabel.font = UIFont.monospacedSystemFont(ofSize: 9.5, weight: .medium)
        benchSummaryLabel.textColor = UIColor(white: 0.96, alpha: 1.0)
        benchSummaryLabel.text = "HYPERBLUR iOS GPU BENCH [RUNNING]\n\(engine.device.name) — Running 4K (σ=64) & 1080p (σ=32) Metal GPU benchmark..."
        benchSummaryLabel.adjustsFontSizeToFitWidth = true
        benchSummaryLabel.minimumScaleFactor = 0.65
        scoreboardContainer.addSubview(benchSummaryLabel)

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            headerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            headerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

            titleLabel.topAnchor.constraint(equalTo: headerContainer.topAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -10),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            subtitleLabel.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 10),
            subtitleLabel.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -10),
            subtitleLabel.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: -8),

            scoreboardContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            scoreboardContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            scoreboardContainer.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -8),

            benchSummaryLabel.topAnchor.constraint(equalTo: scoreboardContainer.topAnchor, constant: 10),
            benchSummaryLabel.leadingAnchor.constraint(equalTo: scoreboardContainer.leadingAnchor, constant: 10),
            benchSummaryLabel.trailingAnchor.constraint(equalTo: scoreboardContainer.trailingAnchor, constant: -10),
            benchSummaryLabel.bottomAnchor.constraint(equalTo: scoreboardContainer.bottomAnchor, constant: -10),
        ])
    }

    private func kickOffBenchmarkAfterInitialRender() {
        guard !hasStartedBenchmark else { return }
        hasStartedBenchmark = true
        benchmarkRunning = true
        mtkView.isPaused = true

        subtitleLabel.text = "\(engine.device.name) • Benchmarking 4K & 1080p (isolated GPU)..."

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let report = self.engine.runFullBenchmarkSuite()
            let tableText = report.formattedCompactTable()

            DispatchQueue.main.async {
                // Reconfigure live showcase textures to match screen drawable
                let dSize = self.mtkView.drawableSize
                if dSize.width > 0 && dSize.height > 0 {
                    self.engine.configureForLiveShowcase(
                        drawableWidth: Int(dSize.width),
                        drawableHeight: Int(dSize.height)
                    )
                }

                self.benchSummaryLabel.text = tableText
                self.benchmarkRunning = false
                self.lastFrameTimestamp = CACurrentMediaTime()
                self.mtkView.isPaused = false
                self.subtitleLabel.text = "\(self.engine.device.name) • Temporal field • target 120 Hz"
            }
        }
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        guard !benchmarkRunning, size.width > 0, size.height > 0 else { return }
        engine.configureForLiveShowcase(drawableWidth: Int(size.width), drawableHeight: Int(size.height))
    }

    func draw(in view: MTKView) {
        guard !benchmarkRunning else { return }

        let now = CACurrentMediaTime()
        let elapsed = lastFrameTimestamp == 0 ? 0 : now - lastFrameTimestamp
        let dt: Float
        if lastFrameTimestamp == 0 {
            dt = 1.0 / 60.0
        } else {
            dt = Float(min(0.05, max(0.001, now - lastFrameTimestamp)))
        }
        lastFrameTimestamp = now

        engine.drawLiveFrame(in: view, dt: dt)

        initialFramesRendered += 1
        if initialFramesRendered == 3 && !hasStartedBenchmark {
            kickOffBenchmarkAfterInitialRender()
            return
        }

        fpsCounter += 1
        fpsAccumTime += elapsed
        if fpsAccumTime >= 0.5 {
            currentFps = Double(fpsCounter) / fpsAccumTime
            fpsCounter = 0
            fpsAccumTime = 0
            let totalMs = engine.lastLiveTotalMs
            subtitleLabel.text = String(
                format: "%@ • %.0f draws/s • GPU %.2f ms",
                engine.device.name, currentFps, totalMs
            )
        }
    }
}
