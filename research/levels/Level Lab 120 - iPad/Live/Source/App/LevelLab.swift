import SwiftUI

#if os(iOS)
  import AVKit
#endif

@main struct PaceApp: App {
  var body: some Scene {
    #if os(macOS)
      WindowGroup("Level Lab 120") { Dashboard().frame(minWidth: 820, minHeight: 480) }.defaultSize(
        width: 1160, height: 652
      ).windowResizability(.contentMinSize)
    #else
      WindowGroup { Dashboard() }
    #endif
  }
}
let mint = Color(red: 0.42, green: 0.98, blue: 0.78)
let amber = Color(red: 1, green: 0.73, blue: 0.38)
let panel = Color(red: 0.025, green: 0.042, blue: 0.063).opacity(0.90)
struct Dashboard: View {
  @StateObject var ui = Screen()
  #if os(iOS)
    @State private var playback: AVPlayer?
    @State private var resume = true
    static let replay = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Replay.mp4")
    static let tabletReplay = FileManager.default.urls(
      for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("iPadReplay.mp4")
    static let stressReplay = FileManager.default.urls(
      for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("StressReplay.mp4")
    private let hasStress = FileManager.default.fileExists(atPath: Self.stressReplay.path)
    private let hasReplay = FileManager.default.fileExists(atPath: Self.replay.path)
    private let hasTablet = FileManager.default.fileExists(atPath: Self.tabletReplay.path)
    func replayButton(_ label: String, _ url: URL) -> some View {
      Button {
        resume = !ui.paused
        ui.paused = true
        ui.renderer?.live = []
        let p = AVPlayer(url: url)
        playback = p
        p.play()
      } label: {
        Label(label, systemImage: "play.rectangle")
          .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 16)
          .padding(.vertical, 11).background(panel, in: Capsule())
      }
    }
  #endif
  var active: Bool { !ui.trialStatus.isEmpty }
  var accent: Color { ui.mode == .compact ? amber : mint }
  var body: some View {
    GeometryReader { geo in
      let wide = geo.size.width > geo.size.height
      ZStack {
        Color.black.ignoresSafeArea()
        Surface(ui: ui).aspectRatio(16.0 / 9.0, contentMode: .fit).overlay {
          GeometryReader { g in
            Color.clear.contentShape(Rectangle()).gesture(
              DragGesture(minimumDistance: 0).onChanged { p in
                if !active {
                  ui.focus = SIMD2(
                    Float(p.location.y / g.size.height),
                    Float(p.location.x / g.size.width - 0.5) * 0.75)
                }
              })
          }
        }
        VStack(spacing: 10) {
          HStack {
            HStack(spacing: 8) {
              Image(systemName: "square.3.layers.3d").foregroundColor(accent)
              Text("LEVEL PROBE").tracking(1.2).font(.system(size: 12, weight: .bold))
              if wide {
                Text(ui.load.label).font(.system(size: 12, design: .monospaced)).foregroundColor(
                  .white.opacity(0.8))
              }
            }.padding(12).background(panel, in: Capsule())
            Spacer()
            #if os(macOS)
              let replay = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(
                "Motion.html")
              if FileManager.default.fileExists(atPath: replay.path) {
                Button {
                  NSWorkspace.shared.open(replay)
                } label: {
                  Label("iPad replay", systemImage: "play.rectangle").font(
                    .system(size: 13, weight: .semibold)
                  ).padding(.horizontal, 14).padding(.vertical, 11).background(panel, in: Capsule())
                }
              }
            #elseif os(iOS) && !targetEnvironment(simulator)
              if wide && !active && geo.size.width >= 780 {
                if hasStress { replayButton("4 vs 6 replay", Self.stressReplay) }
                if hasReplay && geo.size.width >= 1180 {
                  replayButton("iPhone replay", Self.replay)
                }
                if hasTablet && geo.size.width >= 960 {
                  replayButton("Original iPad", Self.tabletReplay)
                }
              }
            #elseif targetEnvironment(simulator)
              if wide { Text("Simulator").font(.caption) }
            #endif
            #if os(iOS)
              MeterView(ui: ui).frame(width: 188, height: 48).background(
                panel, in: RoundedRectangle(cornerRadius: 14))
            #else
              HStack(spacing: 9) {
                Text(ui.fps).font(.system(size: 25, weight: .bold, design: .rounded))
                  .monospacedDigit().foregroundColor(accent)
                VStack(alignment: .leading, spacing: 1) {
                  Text("FPS  /  \(ui.cap) max").font(.system(size: 10, weight: .semibold))
                  Text(ui.info).font(.system(size: 10, design: .monospaced)).foregroundColor(
                    .white.opacity(0.8))
                }
              }.padding(.horizontal, 13).padding(.vertical, 7).background(
                panel, in: RoundedRectangle(cornerRadius: 14))
            #endif
          }
          Spacer()
          if !ui.error.isEmpty { Text(ui.error).foregroundColor(amber).padding().background(panel) }
          if ui.report.count == 2 {
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Text("Displayed frames").font(.headline)
                Spacer()
                Button("Done") { ui.report = [] }
              }
              Text(ui.load.label + " · " + ui.storage.rawValue + (ui.oneFrame ? "  ·  1 in flight" : "  ·  3 in flight")).font(
                .caption
              ).foregroundColor(.white.opacity(0.75))
              Text("6 fields  " + ui.report[0]).foregroundColor(amber)
              Text("4 fields  " + ui.report[1]).foregroundColor(mint)
              Text(
                ui.cap < 120
                  ? "This display cannot show 120 fps."
                  : "Long gaps exceed 10.42 ms. Target 120 Hz."
              ).font(.caption)
            }.font(.system(size: 14, weight: .medium, design: .monospaced)).padding(16).frame(
              maxWidth: 365
            ).background(panel, in: RoundedRectangle(cornerRadius: 16))
          }
          if !wide {
            Text("Rotate for full-screen motion").font(.footnote).foregroundColor(.secondary)
          }
          Group {
            if wide {
              HStack(spacing: 12) {
                toggle
                Spacer()
                if geo.size.width >= 970 { depth }
                Spacer()
                actions
              }
            } else {
              VStack(spacing: 15) {
                toggle
                actions
              }
            }
          }.disabled(active)
        }.padding(.horizontal, 14).padding(.vertical, 10)
        #if os(iOS)
          if let playback {
            ZStack(alignment: .topLeading) {
              Color.black.ignoresSafeArea()
              VideoPlayer(player: playback)
              Button {
                playback.pause()
                self.playback = nil
                ui.paused = !resume
              } label: {
                Label("Back to live", systemImage: "chevron.left").font(.headline)
                  .padding(14).background(panel, in: Capsule())
              }.padding()
            }
          }
        #endif
      }
    }.background(Color.black.ignoresSafeArea()).foregroundColor(.white).preferredColorScheme(.dark)
      .buttonStyle(.plain)
      #if os(iOS)
        .statusBarHidden(true)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
          #if PHONE_LAB
            .onOpenURL { url in
              if url.scheme == "firebase-game-loop" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { ui.renderer?.start(true) }
              }
            }
          #endif
      #endif
  }
  var toggle: some View {
    HStack(spacing: 3) {
      ForEach([Version.compact, Version.four], id: \.self) { v in
        let on = ui.mode == v
        Button {
          ui.mode = v
          ui.report = []
        } label: {
          VStack(spacing: 1) {
            Text("\(v.count) fields").font(.system(size: 15, weight: .bold))
            Text(v == .four ? "4 signed reads" : "2 reads").font(.system(size: 10, weight: .medium))
          }.frame(width: 100, height: 43).foregroundColor(on ? .black : .white).background(
            on ? accent : .clear, in: RoundedRectangle(cornerRadius: 11))
        }
      }
    }.padding(4).background(panel, in: RoundedRectangle(cornerRadius: 14))
  }
  var depth: some View {
    HStack(spacing: 4) {
      ForEach([true, false], id: \.self) { one in
        let selected = one == ui.oneFrame
        Button {
          ui.oneFrame = one
          ui.report = []
        } label: {
          VStack(spacing: 2) {
            Text(one ? "1 frame" : "3 frames").font(.system(size: 14, weight: .bold))
            Text(one ? "Latest input" : "Buffered").font(.system(size: 10, weight: .medium))
          }.frame(width: 94, height: 43).foregroundColor(selected ? .black : .white)
            .background(
              selected ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 11))
        }
      }
    }.padding(4).background(panel, in: RoundedRectangle(cornerRadius: 14))
  }
  var actions: some View {
    HStack(spacing: 14) {
      if active {
        Text("Testing  " + ui.trialStatus).monospacedDigit().foregroundColor(accent)
      } else {
        Button {
          ui.paused.toggle()
          ui.fps = "—"
          ui.info = ui.paused ? "Paused" : "Settling"
          ui.renderer?.live = []
        } label: {
          Image(systemName: ui.paused ? "play.fill" : "pause.fill").frame(width: 23, height: 28)
        }
        Button {
          ui.focus = nil
        } label: {
          Image(systemName: "scope").foregroundColor(ui.focus == nil ? .white : accent).frame(
            width: 26, height: 28)
        }
        Menu {
          Button("4K demo · 1040 px · Fast") {
            ui.storage = .hardware
            ui.oneFrame = false
            ui.load = Load(1040, 3840)
            ui.report = []
          }
          Menu("Field storage") {
            ForEach(FieldStorage.allCases, id: \.self) { format in
              Button {
                ui.storage = format
                ui.report = []
              } label: {
                if ui.storage == format { Label(format.title, systemImage: "checkmark") }
                else { Text(format.title) }
              }
            }
          }
          Button("iPad stress    1 frame · 1360 px") {
            ui.storage = .full
            ui.load = Screen.stress
            ui.oneFrame = true
            ui.report = []
          }
          Button(ui.oneFrame ? "Use 3 frames in flight" : "Use 1 frame in flight") {
            ui.oneFrame.toggle()
            ui.report = []
          }
          Button("Lighter   −16 px") {
            ui.load = Load(max(480, ui.load.grid - 16), ui.load.width)
            ui.report = []
          }
          Button("Heavier   +16 px") {
            ui.load = Load(min(1440, ui.load.grid + 16), ui.load.width)
            ui.report = []
          }
          Button("4K sparse · 480 px") {
            ui.oneFrame = false
            ui.load = Load(480, 3840)
            ui.report = []
          }
          Button("1080p · 1040 px") {
            ui.oneFrame = false
            ui.load = Load(1040, 1920)
            ui.report = []
          }
          Button("Recommended") {
            ui.storage = .full
            ui.load = Screen.recommended
            ui.oneFrame = false
            ui.report = []
          }
          ForEach([3840, 1920], id: \.self) { w in
            Menu(w == 3840 ? "4K output" : "1080p output") {
              ForEach(Array(stride(from: 480, through: 1440, by: 16)), id: \.self) { g in
                Button(Load(g, w).setting.label) {
                  ui.load = Load(g, w)
                  ui.report = []
                }
              }
            }
          }
        } label: {
          Label("\(ui.load.grid) · \(ui.storage.rawValue)", systemImage: "square.grid.3x3")
        }.fixedSize()
        #if targetEnvironment(simulator)
          Text("Preview only").font(.caption).foregroundColor(.secondary)
        #else
          Button {
            ui.renderer?.start()
          } label: {
            Text("Run A/B").fontWeight(.bold).foregroundColor(accent).frame(height: 32)
          }
        #endif
      }
    }.font(.system(size: 14, weight: .medium)).padding(.horizontal, 15).frame(height: 51)
      .background(panel, in: RoundedRectangle(cornerRadius: 14))
  }
}

#if os(iOS)
  final class LiveMeter: UIView {
    let rate = UILabel(), label = UILabel(), info = UILabel()
    override init(frame: CGRect) {
      super.init(frame: frame)
      rate.font = .monospacedDigitSystemFont(ofSize: 25, weight: .bold)
      rate.textAlignment = .right
      label.font = .systemFont(ofSize: 10, weight: .semibold)
      info.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
      label.textColor = .white
      info.textColor = .white.withAlphaComponent(0.86)
      for item in [rate, label, info] { addSubview(item) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
      super.layoutSubviews()
      rate.frame = CGRect(x: 6, y: 3, width: 78, height: 42)
      label.frame = CGRect(x: 95, y: 9, width: 90, height: 14)
      info.frame = CGRect(x: 95, y: 24, width: 90, height: 14)
    }
  }
  struct MeterView: UIViewRepresentable {
    let ui: Screen
    func makeUIView(context: Context) -> LiveMeter {
      let v = LiveMeter(frame: .zero)
      ui.meter = v
      return v
    }
    func updateUIView(_ v: LiveMeter, context: Context) {
      v.rate.textColor = UIColor(ui.mode == .compact ? amber : mint)
      v.rate.text = ui.fps
      v.info.text = ui.info
      v.label.text = "FPS  /  \(ui.cap) max"
    }
  }
#endif
