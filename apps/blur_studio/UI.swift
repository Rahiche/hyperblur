import SwiftUI

let mint = Color(red:0.43,green:0.96,blue:0.80)
let gray = Color(white:0.66)
let panel = Color(red:0.112,green:0.12,blue:0.134)
let black = Color(red:0.061,green:0.066,blue:0.077)
let edge = Color.white.opacity(0.09)
private let modes = ["Accurate","Speed","Classic","Smooth GPU"]
private let tabs = ["Before & after","vs. Gaussian","Difference","vs. Apple"]
private let icons = ["rectangle.split.2x1","circle.lefthalf.filled","circle.dotted","apple.logo"]
private let explanations = ["Rechecks subtle details for a closer Gaussian match.","Fewer checks for a faster preview.","The standard HyperBlur filter.","Metal blur for moving images. Compare live with Apple or pause for Gaussian."]
private func time(_ v: Double?) -> String {
    guard let v else { return "—" }
    return String(format:"%.2f ms",v)
}
private func small(_ title: String) -> some View {
    Text(title.uppercased()).font(.system(size:10.5,weight:.bold)).tracking(1.2).foregroundStyle(gray)
}
struct Hover: ButtonStyle {
    var active = false
    @State private var hover = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.contentShape(Rectangle()).background(hover && !active ? Color.white.opacity(0.08) : .clear,in: RoundedRectangle(cornerRadius:7))
            .opacity(c.isPressed ? 0.65 : 1).onHover { hover = $0 }
    }
}
struct Header: View {
    @ObservedObject var m: Studio
    var body: some View {
        HStack(spacing:9) {
            ZStack {
                ForEach(0..<6,id:\.self) { i in
                    Ellipse().stroke(mint.opacity(0.28+Double(i)*0.14),lineWidth:1.65)
                        .frame(width:20,height:27).offset(x:CGFloat(i)*2.7-6.75)
                }
            }.frame(width:36)
            Text("HyperBlur").font(.system(size:21,weight:.bold)).tracking(-0.8)
            Spacer()
            HStack(spacing:2) {
                ForEach(m.useGPU ? [0,1,3,2] : [0,1,2],id:\.self) { i in
                    Button { m.selectTab(i) } label: {
                        HStack(spacing:7) {
                            Image(systemName:icons[i])
                            Text(tabs[i])
                        }.font(.system(size:13,weight:.medium)).padding(.horizontal,10).frame(height:32)
                            .foregroundStyle(m.tab==i ? .white : gray)
                            .background(m.tab==i ? Color(white:0.22) : .clear,in: RoundedRectangle(cornerRadius:7))
                    }.buttonStyle(Hover(active:m.tab==i))
                }
            }.padding(4).background(panel,in:RoundedRectangle(cornerRadius:10))
            Spacer()
            Button(action:m.open) {
                Label("Open photo",systemImage:"photo.badge.plus").padding(.horizontal,13).frame(height:34)
                    .background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
            }.keyboardShortcut("o")
            Button(action:m.save) {
                Image(systemName:"square.and.arrow.down").frame(width:34,height:34)
                    .background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
            }.keyboardShortcut("s").help("Save the HyperBlur result as PNG").disabled(m.output == nil)
        }.font(.system(size:13,weight:.medium)).buttonStyle(Hover())
    }
}

struct Viewer: View {
    @ObservedObject var m: Studio
    @State private var sweep = false
    @State private var began = Date()
    func tag(_ s: String) -> some View {
        Text(s).font(.system(size:12,weight:.semibold)).padding(.horizontal,12).padding(.vertical,7)
            .background(.black.opacity(0.60),in:Capsule())
    }
    @Environment(\.displayScale) var scale
    var leftImage: CGImage? {
        switch m.tab {
        case 0: return m.original
        case Studio.appleTab: return m.appleImage
        default: return m.gaussian
        }
    }
    @ViewBuilder func layer(_ image: CGImage) -> some View {
        if m.nativeSize {
            GeometryReader { g in
                Image(decorative:image,scale:scale).interpolation(.none)
                    .fixedSize().frame(width:g.size.width, height:g.size.height).clipped()
            }
        } else {
            Image(decorative:image,scale:1).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let mid = m.split*w
            ZStack {
                Color.black.opacity(0.75)
                if m.tab == 2, let map = m.delta {
                    layer(map)
                    if m.different == 0 {
                        VStack(spacing:12) {
                            Image(systemName:"checkmark.circle").font(.system(size:38, weight:.light)).foregroundStyle(mint)
                            Text("Every pixel matches").font(.system(size:21,weight:.semibold))
                            Text("The two rounded RGB images are identical.").foregroundStyle(gray)
                        }
                    } else {
                        VStack { Spacer(); tag(m.different <= 512 ? "Enlarged marks   ·   Yellow  1 level     Red  2+ levels" : "Per pixel   ·   Yellow  1 level     Red  2+ levels").padding(16) }
                    }
                } else if m.tab != 2, let left = leftImage, let right = m.output {
                    layer(right)
                    layer(left).mask(alignment:.leading) { Rectangle().frame(width:max(0,mid)) }
                    VStack { HStack {
                        tag(m.tab == 0 ? "Original" : m.tab == Studio.appleTab ? "Apple MPS" : "Gaussian").opacity(mid>110 ? 1 : 0)
                        Spacer(); tag(m.useGPU ? "Smooth GPU" : "HyperBlur").opacity(w-mid>112 ? 1 : 0)
                    }.padding(17); Spacer() }
                    Rectangle().fill(.white).frame(width:1.5).shadow(radius:3).position(x:mid,y:h/2)
                    Image(systemName:"chevron.left.chevron.right").font(.system(size:12,weight:.bold)).foregroundStyle(.black)
                        .frame(width:39,height:39).background(.white,in:Circle()).shadow(color:.black.opacity(0.32),radius:5,y:2)
                        .position(x:min(w-20,max(20,mid)),y:h/2)
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance:0).onChanged { p in
                            sweep = false; m.split = min(1,max(0,p.location.x/w))
                        }).onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                        .accessibilityLabel("Comparison divider")
                    VStack {
                        Spacer()
                        HStack {
                            Button {
                                if !sweep { began = Date().addingTimeInterval(-acos(1-2*m.split)/1.16) }
                                sweep.toggle()
                            } label: {
                                Label(sweep ? "Stop sweep" : "Auto sweep",systemImage:sweep ? "pause.fill" : "play.fill")
                                    .font(.system(size:12,weight:.semibold)).padding(.horizontal,14).frame(height:34)
                                    .background(.black.opacity(0.56),in:Capsule())
                            }.buttonStyle(.plain)
                            Spacer()
                            if m.isMotion || m.canPan {
                                Button(action:m.toggleMotion) {
                                    tag(m.playing ? "Pause" : m.canPan ? "Play pan" : "Play scene")
                                }.buttonStyle(.plain)
                            }
                        }.padding(17)
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }.frame(width:w,height:h)
        }.background(panel).clipShape(RoundedRectangle(cornerRadius:15,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:15,style:.continuous).strokeBorder(edge))
            .onChange(of:m.tab) { _,_ in sweep = false }
            .onChange(of:m.selected) { _,_ in sweep = false }
            .task(id:sweep) {
                while sweep && !Task.isCancelled {
                    m.split = 0.5 - 0.5*cos(Date().timeIntervalSince(began)*1.16)
                    try? await Task.sleep(for:.milliseconds(16))
                }
            }
    }
}

struct Rail: View {
    @ObservedObject var m: Studio
    var longest: Double {
        if m.useGPU { return max(0.001,m.gpuTimes?.smooth ?? 0,m.gpuTimes?.apple ?? 0) }
        return max(0.001,m.elapsed ?? 0,m.reference ?? 0)
    }
    func bar(_ name: String, _ ms: Double?, _ color: Color) -> some View {
        VStack(spacing:8) {
            HStack { Text(name); Spacer(); Text(time(ms)).monospacedDigit().fontWeight(.medium) }
            GeometryReader { g in
                Capsule().fill(.white.opacity(0.08)).overlay(alignment:.leading) {
                    Capsule().fill(color).frame(width:ms == nil ? 0 : max(3,g.size.width*(ms ?? 0)/longest))
                }
            }.frame(height:5)
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack(alignment:.firstTextBaseline) {
                Text("Blur strength").font(.system(size:16,weight:.semibold))
                Spacer()
                Text("σ \(m.sigma)").font(.system(size:22,weight:.semibold,design:.rounded)).foregroundStyle(mint)
            }
            VStack(spacing:4) {
                Slider(value:Binding(get:{Double(m.sigma)},set:{ m.sigma = Int($0); m.start() }),in:32...96,step:16)
                    .tint(mint).controlSize(.large).accessibilityLabel("Gaussian sigma in pixels")
                HStack {
                    ForEach([32,48,64,80,96],id:\.self) { s in
                        if s != 32 { Spacer() }
                        Button { m.sigma = s; m.start() } label: {
                            Text("\(s)").foregroundStyle(m.sigma == s ? mint : gray)
                        }.buttonStyle(.plain).font(.system(size:12,weight:.medium))
                    }
                }
            }
            Divider()
            small("HyperBlur mode")
            VStack(spacing:2) {
                ForEach([[3,0],[1,2]],id:\.self) { row in
                    HStack(spacing:2) {
                        ForEach(row,id:\.self) { i in
                            let disabled = i == Studio.smoothMode && !m.gpuAvailable
                            Button { m.selectMode(i) } label: {
                                Text(m.isRounding && i == 2 ? "Earlier" : modes[i]).font(.system(size:12.5,weight:.semibold))
                                    .frame(maxWidth:.infinity,minHeight:30)
                                    .foregroundStyle(m.mode == i ? black : gray)
                                    .background(m.mode == i ? mint : .clear,in:RoundedRectangle(cornerRadius:7))
                            }.buttonStyle(Hover(active:m.mode==i)).disabled(disabled).opacity(disabled ? 0.4 : 1)
                                .help(disabled ? "Smooth requires a supported Apple GPU and the bundled Metal library." : explanations[i])
                        }
                    }
                }
            }.padding(3).background(black,in:RoundedRectangle(cornerRadius:9))
            Text(m.isRounding && (m.mode == 0 || m.mode == 2) ? "At σ 64, compare Earlier and Accurate to see the rounding fix." : explanations[m.mode])
                .foregroundStyle(gray).lineSpacing(2).fixedSize(horizontal:false,vertical:true).frame(minHeight:32,alignment:.top)
            Divider()
            HStack {
                small(m.useGPU ? (m.passes==5 ? "GPU · 5-run median" : "GPU time") : (m.passes==5 ? "Median · 5 runs" : "Render time"))
                Spacer()
                Button { m.start(5) } label: {
                    Label("Run 5×",systemImage:"arrow.clockwise").font(.system(size:12,weight:.medium))
                        .padding(5).foregroundStyle(m.playing || m.reference == nil ? gray : mint)
                }.buttonStyle(Hover()).disabled(m.playing || m.reference == nil)
                    .help("Median of five full renders for each method")
            }
            if m.useGPU {
                bar("Smooth GPU",m.gpuTimes?.smooth,mint)
                bar("Apple MPS",m.gpuTimes?.apple,Color(white:0.71))
                VStack(alignment:.leading,spacing:4) {
                    Text("With upload, wait & readback").foregroundStyle(gray)
                    Text("Smooth \(time(m.elapsed))   ·   Apple \(time(m.gpuTimes?.wall))").monospacedDigit()
                }.font(.system(size:11.5)).help("Bars show command buffer GPU time. Totals include transfers and encoding. Image decoding and display are excluded.")
            } else {
                bar("HyperBlur",m.elapsed,mint)
                bar("Gaussian · FP64",m.reference,Color(white:0.71))
                if let a = m.elapsed, let b = m.reference {
                    HStack(alignment:.firstTextBaseline,spacing:6) {
                        Text(String(format:"%.1f×",b/a)).font(.system(size:27,weight:.semibold,design:.rounded)).foregroundStyle(mint)
                        Text("relative to Gaussian FFT").font(.system(size:11.5)).foregroundStyle(gray)
                    }.help("Same frame and sigma, with setup. Excludes display and image decoding.")
                } else { Text(m.playing ? "Pause to compare with Gaussian." : "Rendering…").foregroundStyle(gray).frame(height:32) }
            }
            Spacer(minLength:0)
            Divider()
            VStack(alignment:.leading,spacing:8) {
                HStack(spacing:7) {
                    Image(systemName:m.reference == nil ? "waveform" : m.different == 0 ? "checkmark.circle.fill" : "circle.dotted")
                        .foregroundStyle(m.different==0 || m.reference==nil ? mint : .orange)
                    Text(m.reference == nil ? (m.playing ? "Live input" : "Comparing…") : (m.different == 0 ? "All pixels match" : "\(m.different.formatted()) pixels differ")).fontWeight(.semibold)
                }
                Text(m.reference == nil ? (m.useGPU ? (m.playing ? "Pause for a Gaussian error check" : "Calculating Gaussian error…") : "Single CPU thread") : (m.reran ? "Work limit reached · FFT fallback" : "Max RGB error vs. Gaussian  \(m.peak) / 255"))
                    .foregroundStyle(gray).font(.system(size:12))
            }
        }.font(.system(size:13)).padding(21).frame(width:308)
            .background(panel,in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(edge))
    }
}

struct Content: View {
    @ObservedObject var m: Studio
    var body: some View {
        VStack(spacing:22) {
            Header(m:m)
            HStack(alignment:.top,spacing:22) {
                VStack(alignment:.leading,spacing:16) {
                    Viewer(m:m)
                    HStack(alignment:.firstTextBaseline,spacing:11) {
                        Text(m.sample.name).font(.system(size:20,weight:.semibold)).tracking(-0.4).lineLimit(1)
                        Text(m.dimensions).font(.system(size:13)).foregroundStyle(gray).fixedSize()
                        Spacer()
                        Text(m.tab == 2 ? "vs. Gaussian" : "Drag the divider").foregroundStyle(gray).font(.system(size:12))
                        Button { m.nativeSize.toggle() } label: {
                            Text(m.nativeSize ? "Fit" : "1:1").font(.system(size:12,weight:.semibold))
                                .foregroundStyle(mint).frame(width:40,height:24)
                                .background(mint.opacity(0.12),in:RoundedRectangle(cornerRadius:6))
                        }.buttonStyle(.plain).help("Toggle a centered crop at one image pixel per display pixel")
                    }
                    HStack(spacing:11) {
                        ForEach(m.samples.indices,id:\.self) { i in
                            let v = m.samples[i]
                            Button { m.choose(i) } label: {
                                VStack(spacing:7) {
                                    GeometryReader { g in
                                        Image(decorative:v.thumb,scale:1).resizable().scaledToFill()
                                            .frame(width:g.size.width,height:g.size.height).clipped()
                                            .clipShape(RoundedRectangle(cornerRadius:7))
                                            .overlay(alignment:.bottomTrailing) {
                                                if v.animated { Image(systemName:"play.fill").font(.caption).padding(6).background(.black.opacity(0.6),in:Circle()).padding(5) }
                                                if v.crop { Text("4K").font(.system(size:10,weight:.bold)).padding(4).background(.black.opacity(0.6),in:RoundedRectangle(cornerRadius:4)).padding(5) }
                                            }
                                    }.frame(height:67).padding(3)
                                        .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(i==m.selected ? mint : .clear,lineWidth:2))
                                    Text(v.name).font(.system(size:12,weight:.medium)).lineLimit(1).foregroundStyle(i==m.selected ? mint : gray)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).help(v.name)
                        }
                    }.frame(height:96)
                }
                Rail(m:m)
            }
        }.padding(.horizontal,25).padding(.top,6).padding(.bottom,23)
            .foregroundStyle(.white).background(black).preferredColorScheme(.dark)
            .alert("HyperBlur",isPresented:Binding(get:{m.error != nil},set:{_ in m.error = nil})) {
                Button("OK") { m.error = nil }
            } message:{Text(m.error ?? "")}
    }
}
