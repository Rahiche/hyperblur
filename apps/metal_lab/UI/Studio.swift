import Metal
import SwiftUI
import UniformTypeIdentifiers

private let accent = Color(red: 0.62, green: 0.59, blue: 1)
private let mint = Color(red: 0.40, green: 0.89, blue: 0.76)
private let faint = Color.white.opacity(0.58)
private let stroke = Color.white.opacity(0.10)

final class Studio: ObservableObject {
  let gpu: GPU
  @Published var display = Display()
  @Published var busy = false
  @Published var error: String?
  @Published var latest: Result?
  @Published var thumbnails = [Scene: CGImage]()
  private var measured: Selection?
  private var started = false
  var result: Result? { measured == display.selection ? latest : nil }

  init(_ gpu: GPU) {
    self.gpu = gpu
    for s in Scene.allCases where s != .custom { thumbnail(s) }
  }
  func thumbnail(_ scene: Scene) {
    let size = Size(360, 202)
    thumbnails[scene] = try? makeImage(size, scene.pixels(size, url: display.selection.file))
  }
  func report(_ e: Error) {
    DispatchQueue.main.async {
      self.display.motion = false
      self.error = "Couldn’t finish the operation. \(e)"
    }
  }
  func start() {
    guard !started else { return }
    started = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
      if self.display == Display() && self.measured == nil { self.run() }
    }
  }
  func run() {
    guard !busy else { return }
    let choice = display.selection
    display.motion = false
    busy = true
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let result = try autoreleasepool {
          let g = try GPU()
          let frames = try sceneInputs(g, choice.size, scene: choice.scene, url: choice.file)
          return try measure(
            g, choice.size, choice.strength, inputs: frames, seed: 731, rounds: 90,
            verifyChange: false)
        }
        DispatchQueue.main.async {
          self.measured = choice
          self.latest = result
          self.busy = false
        }
      } catch {
        self.report(error)
        DispatchQueue.main.async { self.busy = false }
      }
    }
  }
  func openImage() {
    guard !busy else { return }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let size = Size(360, 202)
      let preview = try makeImage(size, photo(url, size))
      thumbnails[.custom] = preview
      display.selection.file = url
      display.selection.scene = .custom
    } catch { report(error) }
  }
  func save(csv: Bool) {
    let choice = display.selection
    let panel = NSSavePanel()
    panel.allowedContentTypes = [csv ? .commaSeparatedText : .png]
    panel.nameFieldStringValue =
      "HyperBlur-\(choice.size.w)-\(choice.strength).\(csv ? "csv" : "png")"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      if csv, let result {
        try (Result.header + result.csv).write(to: url, atomically: true, encoding: .utf8)
      } else if !csv {
        let s = choice.size
        let src = try gpu.upload(s, choice.scene.pixels(s, url: choice.file))
        let data = try gpu.run(
          gpu.operation(.hyper, s, Float(choice.strength)), src, gpu.texture(s))
        try savePNG(makeImage(s, data), url)
      }
    } catch { report(error) }
  }
}

private struct SoftButton: ButtonStyle {
  var primary = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 13, weight: .medium))
      .padding(.horizontal, 13).frame(height: 34)
      .foregroundStyle(primary ? Color.black : .white)
      .background(
        primary ? accent : Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 9)
      )
      .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(stroke))
      .opacity(configuration.isPressed ? 0.65 : 1)
  }
}
private struct Segments<T: Hashable & RawRepresentable>: View where T.RawValue == String {
  let options: [T]
  @Binding var value: T
  var body: some View {
    HStack(spacing: 2) {
      ForEach(options, id: \.self) { item in
        Button {
          value = item
        } label: {
          Text(item.rawValue).lineLimit(1).font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 11).frame(height: 27)
            .foregroundStyle(value == item ? .white : faint)
            .background(
              value == item ? Color.white.opacity(0.14) : .clear,
              in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
    }.padding(3).background(.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 9))
  }
}

struct StudioView: View {
  @ObservedObject var model: Studio
  var choice: Selection { model.display.selection }
  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 16) {
          controls
          Spacer(minLength: 0)
          preview
          Spacer(minLength: 0)
          gallery
        }.padding(22)
        Divider()
        sidebar.frame(width: 269).padding(23).background(Color.white.opacity(0.022))
      }
    }
    .frame(minWidth: 1050, minHeight: 665)
    .background(Color(red: 0.075, green: 0.077, blue: 0.097))
    .foregroundStyle(.white).tint(accent)
    .preferredColorScheme(.dark)
    .disabled(model.busy)
    .onAppear { model.start() }
    .alert(
      "HyperBlur",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("OK") { model.error = nil }
    } message: {
      Text(model.error ?? "")
    }
  }
  private var header: some View {
    HStack(spacing: 12) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 39, height: 39)
      Text("HyperBlur").font(.system(size: 21, weight: .semibold)).tracking(-0.65)
      Divider().frame(height: 18)
      Text("Metal Lab").font(.system(size: 14, weight: .medium)).foregroundStyle(faint)
      Spacer()
      HStack(spacing: 6) {
        Circle().fill(mint).frame(width: 6, height: 6)
        Text(model.gpu.device.name).foregroundStyle(.secondary)
      }.font(.system(size: 12, weight: .medium)).padding(.trailing, 8)
      Button {
        model.openImage()
      } label: {
        Label("Open image", systemImage: "folder")
      }
      .keyboardShortcut("o")
      Button {
        model.save(csv: false)
      } label: {
        Label("Export PNG", systemImage: "square.and.arrow.up")
      }
      .keyboardShortcut("s").help("Save the full HyperBlur image at rest")
    }
    .buttonStyle(SoftButton()).padding(.horizontal, 22).frame(height: 64)
  }
  private var controls: some View {
    HStack(spacing: 10) {
      Segments(options: Layout.allCases, value: $model.display.layout)
      if model.display.layout != .solo {
        Text("Compare with").font(.system(size: 12)).foregroundStyle(faint).padding(.leading, 6)
        Segments(options: Side.allCases, value: $model.display.side)
      }
      Spacer()
      Button {
        model.display.motion.toggle()
      } label: {
        Label(
          model.display.motion ? "Pause" : "Motion",
          systemImage: model.display.motion ? "pause.fill" : "play.fill")
      }.buttonStyle(SoftButton()).keyboardShortcut(.space, modifiers: [])
    }
  }
  private func label(_ text: String, _ color: Color) -> some View {
    HStack(spacing: 7) {
      Circle().fill(color).frame(width: 7, height: 7)
      Text(text).font(.system(size: 12, weight: .medium))
    }.padding(.vertical, 7).padding(.horizontal, 11).background(.black.opacity(0.64), in: Capsule())
  }
  private var preview: some View {
    Color.black.aspectRatio(16 / 9, contentMode: .fit)
      .overlay {
        Viewport(gpu: model.gpu, display: model.display, failure: model.report)
      }.overlay {
        GeometryReader { proxy in
          let w = proxy.size.width
          let h = proxy.size.height
          let f = model.display.layout == .pair ? 0.5 : model.display.fraction
          if model.display.layout != .solo {
            Rectangle().fill(.white.opacity(0.85)).frame(width: 1.5).position(x: w * f, y: h / 2)
            if model.display.layout == .wipe {
              Image(systemName: "chevron.left.chevron.right").font(.system(size: 11, weight: .bold))
                .foregroundStyle(.black).frame(width: 34, height: 34)
                .background(.white, in: Circle()).shadow(color: .black.opacity(0.3), radius: 4)
                .position(x: w * f, y: h / 2)
            }
          }
          HStack {
            if model.display.layout != .solo && f * w > 130 {
              label(model.display.side.method?.title ?? "Original", .white)
            }
            Spacer()
            if model.display.layout == .solo || (1 - f) * w > 130 { label("HyperBlur", accent) }
          }.padding(16)
          if model.display.layout == .wipe {
            Color.clear.contentShape(Rectangle())
              .gesture(
                DragGesture(minimumDistance: 0).onChanged { v in
                  model.display.fraction = min(0.995, max(0.005, v.location.x / w))
                }
              ).onTapGesture(count: 2) { model.display.fraction = 0.5 }
              .accessibilityLabel("Drag to compare")
          }
        }
      }.clipShape(RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(stroke))
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
  private var gallery: some View {
    HStack(spacing: 12) {
      ForEach(Scene.allCases, id: \.self) { scene in
        let selected = choice.scene == scene
        Button {
          if scene == .custom && choice.file == nil {
            model.openImage()
          } else {
            model.display.selection.scene = scene
          }
        } label: {
          ZStack(alignment: .bottomLeading) {
            if let image = model.thumbnails[scene] {
              Color.clear.overlay { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                .clipped()
              LinearGradient(
                colors: [.clear, .black.opacity(0.88)], startPoint: .center, endPoint: .bottom)
              Text(scene.rawValue).font(.system(size: 12, weight: .semibold)).padding(10)
            } else {
              VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 17))
                Text("Add image").font(.system(size: 12, weight: .medium))
              }.foregroundStyle(faint).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.05))
            }
          }.frame(maxWidth: .infinity).frame(height: 82).clipShape(
            RoundedRectangle(cornerRadius: 10)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 10).strokeBorder(
              selected ? accent : stroke, lineWidth: selected ? 2.5 : 1)
          )
          .contentShape(Rectangle())
        }.buttonStyle(.plain).help(
          scene == .custom ? choice.file?.lastPathComponent ?? "Choose an image" : scene.rawValue)
      }
    }
  }
  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Blur strength").font(.system(size: 16, weight: .semibold))
        Spacer()
        Text("\(choice.strength) px").monospacedDigit().font(.system(size: 15, weight: .semibold))
          .foregroundStyle(accent)
      }
      Slider(
        value: Binding(
          get: { Double(choice.strength) },
          set: { model.display.selection.strength = Int($0.rounded()) }), in: 12...80
      ).accessibilityLabel("Blur strength")
      HStack(spacing: 7) {
        ForEach([12, 16, 32, 48, 64, 80], id: \.self) { value in
          Button {
            model.display.selection.strength = value
          } label: {
            Text("\(value)").font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity)
              .frame(height: 26)
              .foregroundStyle(choice.strength == value ? accent : .white.opacity(0.8))
              .background(
                choice.strength == value ? accent.opacity(0.19) : .white.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 7))
          }.buttonStyle(.plain)
        }
      }
      HStack {
        Text("Output").foregroundStyle(.secondary)
        Spacer()
        Picker("Output", selection: $model.display.selection.size) {
          Text("1920 × 1080").tag(Size.hd)
          Text("3840 × 2160").tag(Size.uhd)
        }.labelsHidden().frame(width: 145)
      }
      Divider().padding(.vertical, 3)
      HStack {
        Text("GPU time").font(.system(size: 16, weight: .semibold))
        Spacer()
        if model.result != nil && !model.busy {
          Button {
            model.save(csv: true)
          } label: {
            Label("CSV", systemImage: "arrow.down.to.line")
          }
          .buttonStyle(.plain).foregroundStyle(accent).help("Export all timings")
        }
      }
      if model.busy {
        Spacer()
        VStack(spacing: 13) {
          ProgressView().controlSize(.small)
          Text("Matching edges and timing…").foregroundStyle(faint)
        }.frame(maxWidth: .infinity)
        Spacer()
      } else if let result = model.result {
        scores(result)
        Spacer(minLength: 0)
      } else {
        Spacer()
        VStack(spacing: 12) {
          Image(systemName: "chart.bar.xaxis").font(.system(size: 28)).foregroundStyle(accent)
          Text("Compare all three filters").fontWeight(.medium)
          Text("Run a test at this strength and resolution to measure GPU time.").foregroundStyle(
            faint
          ).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity)
        Spacer()
      }
      Button {
        model.run()
      } label: {
        Label(model.busy ? "Measuring…" : "Run benchmark", systemImage: "stopwatch").frame(
          maxWidth: .infinity)
      }.buttonStyle(SoftButton(primary: true)).keyboardShortcut("r")
      Text("90 frames per filter  ·  12 warmups\nFull-size BGRA8 output  ·  Clamped edges")
        .font(.system(size: 11)).foregroundStyle(faint).lineSpacing(3).fixedSize(
          horizontal: false, vertical: true)
    }
  }
  private func scores(_ result: Result) -> some View {
    let rows = result.scores
    let ratio = min(rows[1].median, rows[2].median) / rows[0].median
    let maximum = rows.map(\.median).max()!
    return VStack(alignment: .leading, spacing: 11) {
      HStack {
        Text("Milliseconds")
        Spacer()
        Text("Median").frame(width: 54, alignment: .trailing)
        Text("P95").frame(width: 54, alignment: .trailing)
      }.font(.system(size: 11)).foregroundStyle(faint)
      ForEach(rows) { row in
        let color =
          row.method == .hyper ? accent : row.method == .mps ? mint : Color.white.opacity(0.65)
        VStack(spacing: 8) {
          HStack {
            Text(row.method.title).foregroundStyle(color).fontWeight(.medium)
            Spacer()
            Text(format(row.median)).frame(width: 54, alignment: .trailing)
            Text(format(row.p95)).frame(width: 54, alignment: .trailing).foregroundStyle(.secondary)
          }.monospacedDigit()
          GeometryReader { proxy in
            Capsule().fill(Color.white.opacity(0.08))
              .overlay(alignment: .leading) {
                Capsule().fill(color).frame(width: proxy.size.width * row.median / maximum)
              }
          }.frame(height: 5)
        }.help("Measured 10–90% edge width  \(format(row.spread,1)) px")
      }
      Divider().padding(.vertical, 2)
      HStack(alignment: .firstTextBaseline, spacing: 9) {
        Text(format(max(ratio, 1 / ratio), 2) + "×").font(
          .system(size: 27, weight: .semibold, design: .rounded)
        ).foregroundStyle(ratio > 1 ? mint : .orange)
        Text(ratio > 1 ? "HyperBlur speedup" : "Apple speedup").font(
          .system(size: 12, weight: .medium))
      }
      Text(
        "Faster Apple median vs HyperBlur\nEdge spread  \(rows.map{format($0.spread,1)}.joined(separator:" / ")) px"
      )
      .font(.system(size: 11)).foregroundStyle(faint).lineSpacing(3).fixedSize(
        horizontal: false, vertical: true)
    }
  }
}
