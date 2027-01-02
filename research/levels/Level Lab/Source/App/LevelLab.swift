import SwiftUI

@main struct LabApp: App {
  var body: some Scene {
    #if os(macOS)
      WindowGroup("Level Lab") { Lab().frame(minWidth: 900, minHeight: 600) }.defaultSize(
        width: 1130, height: 700
      ).windowResizability(.contentMinSize)
    #else
      WindowGroup { Lab() }
    #endif
  }
}

let mint = Color(red: 0.43, green: 0.95, blue: 0.78)
let amber = Color(red: 1, green: 0.76, blue: 0.46)
let bg = Color(red: 0.042, green: 0.057, blue: 0.078)
struct Lab: View {
  @StateObject private var ui = Screen()
  @State var details = false
  var body: some View {
    GeometryReader { geo in
      let wide = geo.size.width > 750 && geo.size.height > 500
      Group {
        if wide {
          HStack(spacing: 22) {
            VStack(spacing: 18) {
              header
              scene
              controls
            }
            ScrollView { metrics }.frame(width: 282)
          }.padding(22)
        } else {
          ScrollView {
            VStack(spacing: 15) {
              header
              scene
              controls
              metrics
            }.padding(16)
          }
        }
      }.frame(width: geo.size.width, height: geo.size.height)
    }.foregroundColor(.white).background(bg.ignoresSafeArea()).preferredColorScheme(.dark)
      .buttonStyle(.plain)
      .sheet(isPresented: $details) { ProofView(text: ui.probe) }
      #if PHONE_LAB && os(iOS)
        .onOpenURL { url in
          if url.scheme == "firebase-game-loop" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { ui.renderer?.benchmark(url) }
          }
        }
      #endif
  }
  var header: some View {
    HStack(spacing: 10) {
      Image(systemName: "square.3.layers.3d").foregroundColor(mint).font(
        .system(size: 23, weight: .semibold))
      Text("Level Lab").font(.system(size: 23, weight: .bold, design: .rounded))
      Spacer()
      Button {
        details = true
      } label: {
        Label("Why 13 bits?", systemImage: "questionmark.circle").foregroundColor(
          .white.opacity(0.8)
        ).font(.system(size: 13, weight: .medium))
      }
    }
  }
  var scene: some View {
    Preview(ui: ui)
      .overlay {
        GeometryReader { g in
          Color.clear.contentShape(Rectangle()).gesture(
            DragGesture(minimumDistance: 0).onChanged { pt in
              ui.hand = SIMD2(
                Float(pt.location.y / g.size.height),
                Float(pt.location.x / g.size.width - 0.5) * 0.84)
            })
        }
      }
      .overlay(alignment: .topLeading) {
        if ui.choice >= 2 {
          HStack {
            tag(ui.choice == 3 ? "RGB difference  ×128" : "12-bit")
            Spacer()
            if ui.choice == 2 { tag("13-bit") }
          }.padding(12)
        }
      }
      .overlay(alignment: .bottomLeading) {
        if !ui.live.isEmpty {
          tag("Live GPU   " + ui.live + (ui.choice > 1 ? "  ·  both" : "")).padding(12)
        }
      }
      .overlay {
        if ui.busy {
          ZStack {
            bg.opacity(0.84)
            VStack(spacing: 14) {
              ProgressView()
              Text(ui.status).font(.callout)
              Text("Offscreen GPU test").font(.caption).foregroundColor(mint)
            }
          }
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 16))
  }
  func tag(_ s: String) -> some View {
    Text(s).font(.system(size: 11, weight: .medium, design: .monospaced)).padding(.horizontal, 9)
      .padding(.vertical, 6).background(Color.black.opacity(0.72), in: Capsule())
  }
  var controls: some View {
    VStack(spacing: 16) {
      HStack(spacing: 3) {
        ForEach(0..<4, id: \.self) { i in
          Button {
            ui.choice = i
          } label: {
            Text(["12-bit", "13-bit", "Split", "Δ ×128"][i]).font(
              .system(size: 14, weight: .semibold)
            )
            .frame(maxWidth: .infinity).padding(.vertical, 10).foregroundColor(
              ui.choice == i ? bg : .white
            )
            .background(
              ui.choice == i ? (i == 0 ? amber : mint) : .clear,
              in: RoundedRectangle(cornerRadius: 9))
          }
        }
      }.padding(4).background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
      HStack(spacing: 10) {
        Button {
          ui.paused.toggle()
        } label: {
          Image(systemName: ui.paused ? "play.fill" : "pause.fill").frame(width: 28, height: 26)
        }
        Menu {
          ForEach(0..<3, id: \.self) { i in
            Button(["Sequence", "Tokyo", "Alps"][i]) { ui.photo = i }
          }
        } label: {
          Label(["Sequence", "Tokyo", "Alps"][ui.photo], systemImage: "photo")
        }.fixedSize()
        Spacer()
        Button {
          ui.hand = nil
        } label: {
          Label(ui.hand == nil ? "Drag to focus" : "Reset focus", systemImage: "scope")
            .foregroundColor(ui.hand == nil ? Color.gray : mint)
        }
      }.font(.system(size: 13, weight: .medium))
    }.disabled(ui.busy)
  }
  var metrics: some View {
    VStack(alignment: .leading, spacing: 17) {
      #if targetEnvironment(simulator)
        Text("Simulator preview · Use physical hardware for timings and allocations.").font(
          .caption
        ).foregroundColor(amber)
      #endif
      Text("GPU COMPARISON").tracking(1.7).font(.system(size: 11, weight: .bold)).foregroundColor(
        mint)
      Menu {
        ForEach(Setting.presets.indices, id: \.self) { i in
          Button(Setting.presets[i].label) { ui.preset = i }
        }
      } label: {
        Text(ui.f.label).font(.system(size: 15, weight: .medium, design: .rounded))
      }.fixedSize().disabled(ui.busy)
      Text(
        "Output  \(String(ui.f.width)) × \(String(ui.f.height))   /   Grid  1∶\(String(ui.f.scale))"
      ).font(.caption)
        .foregroundColor(.secondary)
      if let b = ui.last[ui.preset] {
        if b.bytes[0] > 0 && b.bytes[1] > 0 {
          stat(
            "Stored levels", memory(b.bytes[0]), memory(b.bytes[1]),
            1 - Double(b.bytes[1]) / Double(b.bytes[0]))
          Text(
            memory(b.bytes[0] - b.bytes[1]) + " saved in the stack\n"
              + memory(b.bytes[0] - b.bytes[1] + b.bytes[2] - b.bytes[3]) + " including scratch"
          ).font(.system(size: 13, weight: .medium)).foregroundColor(mint)
        } else {
          stat("Stored levels", "7 images", "6 images", 1.0 / 7)
          Text("This device did not report texture allocations.").font(.caption).foregroundColor(
            amber)
        }
        times("Build only", b, "build")
        times("Full pipeline", b, "frame")
        Text(
          "Median Metal time over 96 paired frames. Full includes the source, grid, levels and output. Display is excluded."
        ).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
      } else {
        stat("Stored levels", "7 images", "6 images", 1.0 / 7)
        Text(
          "One less image to store and filter. Measure the actual texture allocation and GPU cost on this device."
        ).font(.system(size: 14)).lineSpacing(4).foregroundColor(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }
      Button {
        ui.benchmark()
      } label: {
        Label(
          ui.busy ? "Measuring…" : (ui.last[ui.preset] == nil ? "Run comparison" : "Run again"),
          systemImage: "speedometer"
        ).font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 13)
          .background(mint, in: RoundedRectangle(cornerRadius: 12)).foregroundColor(bg)
      }.disabled(ui.busy)
      if !ui.error.isEmpty { Text(ui.error).font(.caption).foregroundColor(amber) }
      Text(
        ui.f.fp32
          ? "FP32 grids approximate the ideal filters. The proof applies before texture rounding."
          : "FP16 is an exploratory storage option. Rounding can cross the two-code limit."
      ).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }.padding(18).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18))
  }
  func times(_ title: String, _ b: Bench, _ stage: String) -> some View {
    let x = b.time(stage, .baseline)
    let y = b.time(stage, .compact)
    return stat(title, fmt(x, 4) + " ms", fmt(y, 4) + " ms", 1 - y / x)
  }
  func stat(_ title: String, _ a: String, _ b: String, _ saving: Double) -> some View {
    VStack(spacing: 8) {
      HStack {
        Text(title).font(.system(size: 14, weight: .semibold))
        Spacer()
        Text((saving >= 0 ? "−" : "+") + fmt(abs(saving * 100), 1) + "%").font(
          .system(size: 15, weight: .bold, design: .rounded)
        ).foregroundColor(saving >= 0 ? mint : amber)
      }
      ForEach(0..<2, id: \.self) { i in
        HStack(spacing: 7) {
          Text(i == 0 ? "12" : "13").font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundColor(i == 0 ? amber : mint)
          GeometryReader { g in
            Capsule().fill(i == 0 ? amber : mint).frame(
              width: g.size.width * CGFloat(i == 0 ? min(1, 1 / (1 - saving)) : min(1, 1 - saving)))
          }.frame(height: 6)
          Text(i == 0 ? a : b).font(.system(size: 12, design: .monospaced))
        }
      }
    }
  }
}
struct ProofView: View {
  let text: String
  @Environment(\.dismiss) var dismiss
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        HStack {
          Text("Why one bit matters").font(.title2.bold())
          Spacer()
          Button("Done") { dismiss() }.foregroundColor(mint)
        }
        Text(
          "Each pixel mixes two neighboring blur levels. A 12-bit weight has 4,096 settings. A 13-bit weight doubles that, reducing the worst rounding error."
        )
        Text(
          "For this 19 × 19 filter family, seven levels are necessary at 12 bits. Six suffice at 13 bits for a worst-case tolerance of 2 out of 255 on the shared grid. This is a limit on the exact model."
        )
        HStack(spacing: 18) {
          Canvas { ctx, size in
            let w = size.width / 19
            for i in 0..<361 where Witness.image[i] > 0 {
              ctx.fill(
                Path(
                  CGRect(
                    x: CGFloat(i % 19) * w, y: CGFloat(i / 19) * w, width: w + 0.1, height: w + 0.1)
                ), with: .color(mint))
            }
          }.frame(width: 95, height: 95).background(Color.black)
          Text("At σ = 60.50942 this patch makes the 12-bit blend with six levels miss the target.")
            .font(.callout)
        }
        if text.isEmpty {
          Text("Run the comparison to test this patch on your GPU.").foregroundColor(mint)
        } else {
          Text("Measured error  /  codes").font(.headline)
          ForEach(text.split(separator: "\n").dropFirst().map(String.init), id: \.self) { row in
            let v = row.split(separator: ",")
            let x = Double(v[8]) ?? 0
            HStack {
              Text("FP\(v[0]) · \(v[1]) bits · \(v[2]) levels")
              Spacer()
              Text(fmt(x, 6)).foregroundColor(x > 2 ? amber : mint)
            }.font(.system(size: 13, design: .monospaced))
          }
        }
        Text(
          "The proof concerns all input patches before finite-precision texture storage. This example tests one patch. A smaller reduction factor gives lighter blur at the same grid variance."
        ).font(.caption).foregroundColor(.secondary)
      }.padding(24).frame(maxWidth: 540)
    }.background(bg).preferredColorScheme(.dark)
      #if os(macOS)
        .frame(width: 500, height: 610)
      #endif
  }
}
