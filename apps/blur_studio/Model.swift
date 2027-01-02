import SwiftUI
import UniformTypeIdentifiers

struct Sample: Identifiable {
    var id: String
    var name: String
    var url: URL?
    var crop = false
    var thumb: CGImage
    var animated: Bool { id == "motion" || id == "stripes" }
    func frame(_ time: Double) -> Frame? {
        if let u = url { return Frame.load(u,crop:crop) }
        if id == "stripes" { return .stripes(time) }
        return id == "motion" ? .spectrum(time) : .lines(small:false)
    }
}

final class Studio: ObservableObject {
    @Published var samples = [Sample]()
    @Published var selected = 0
    @Published var sigma = 48
    @Published var mode = 0
    @Published var tab = 0
    @Published var split = 0.53
    @Published var playing = false
    @Published var original: CGImage?
    @Published var output: CGImage?
    @Published var gaussian: CGImage?
    @Published var appleImage: CGImage?
    @Published var gpuTimes: (smooth: Double?, apple: Double?, wall: Double)?
    @Published var nativeSize = false
    @Published var delta: CGImage?
    @Published var elapsed: Double?
    @Published var reference: Double?
    @Published var different = 0
    @Published var peak = 0
    @Published var passes = 1
    @Published var reran = false
    @Published var error: String?
    static let smoothMode = 3
    static let appleTab = 3
    private let gpu: StudioGPU?
    var gpuAvailable: Bool { gpu != nil }
    var useGPU: Bool { mode == Self.smoothMode }
    private var previousMode = 0
    private var previousSigma = 48
    private var photo: Frame?
    var frame: Frame?
    var item: DispatchWorkItem?
    var version = 0
    let worker = DispatchQueue(label:"studio.render", qos:.userInitiated)
    var clock = 0.0
    var last = 0.0
    var sample: Sample { samples[selected] }
    var isRounding: Bool { sample.id == "rounding" }
    var isMotion: Bool { sample.animated }
    var canPan: Bool { sample.url != nil && !isRounding }
    var dimensions: String {
        if let a = original { return "\(a.width) × \(a.height)" }
        return "Loading…"
    }
    init(enableGPU: Bool = true) {
        do {
            gpu = enableGPU ? try StudioGPU() : nil
        } catch {
            NSLog("Smooth GPU unavailable: %@", String(describing:error))
            gpu = nil
        }
        func add(_ key: String, _ name: String, _ crop: Bool = false) {
            if let u = Bundle.main.url(forResource:key,withExtension:key == "rounding" ? "png" : "jpg"), let im = Frame.load(u,thumbnail:true) {
                samples.append(Sample(id:key,name:name,url:u,crop:crop,thumb:im.image))
            }
        }
        add("tokyo_neon","Tokyo rain")
        add("alpine_golden","Alpine glow")
        add("kyoto","Kyoto garden",true)
        add("duck","Still water",true)
        add("rounding","Rounding")
        samples.append(Sample(id:"stripes",name:"Stripes",thumb:Frame.stripes(0,small:true).image))
        samples.append(Sample(id:"lines",name:"Starburst",thumb:Frame.lines(small:true).image))
        samples.append(Sample(id:"motion",name:"Light play",thumb:Frame.spectrum(0,small:true).image))
        if gpuAvailable {
            mode = Self.smoothMode
            sigma = 64
            selected = samples.firstIndex { $0.id == "kyoto" } ?? 0
        }
    }
    func selectMode(_ i: Int) {
        if i == Self.smoothMode && !gpuAvailable { return }
        mode = i
        if tab == Self.appleTab && !useGPU { tab = 0 }
        start()
    }
    func choose(_ i: Int) {
        playing = false
        if isRounding { mode = previousMode; sigma = previousSigma; tab = 0 }
        selected = i
        if isRounding {
            previousMode = mode; previousSigma = sigma
            mode = 0; sigma = 64; tab = 2
        }
        original = nil; frame = nil; photo = nil; output = nil; appleImage = nil
        gpuTimes = nil; nativeSize = false
        clock = 0
        if isMotion {
            if tab != Self.appleTab { tab = 0 }
            playing = true; last = CACurrentMediaTime()
        }
        start()
    }
    func selectTab(_ i: Int) {
        if i == Self.appleTab && !useGPU { return }
        if (i == 1 || i == 2) && playing { toggleMotion() }
        tab = i
        if split < 0.05 || split > 0.95 { split = 0.5 }
    }
    func toggleMotion() {
        playing.toggle()
        if playing {
            if tab != Self.appleTab { tab = 0 }
            last = CACurrentMediaTime()
        }
        start()
    }
    func start(_ count: Int = 1) {
        item?.cancel()
        version += 1
        let id = version, source = sample, s = sigma, path = isRounding && mode == 2 ? 4 : mode, live = playing
        let old = frame, gpu = self.gpu, base = photo, pan = canPan
        let metal = useGPU
        if !live || metal != (gpuTimes != nil) {
            elapsed = nil; output = nil; appleImage = nil; gpuTimes = nil
        }
        reference = nil; gaussian = nil; delta = nil; error = nil; passes = count; reran = false
        let now = CACurrentMediaTime()
        if live { clock += min(0.1, now - last); last = now }
        let t = clock
        let job = DispatchWorkItem { [weak self] in
            autoreleasepool {
                func failed(_ message: String) {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.version == id else { return }
                        self.playing = false
                        self.error = message
                    }
                }
                guard let original = (pan ? base : live ? nil : old) ?? source.frame(t) else {
                    failed("Couldn’t load this image. Try a different photo.")
                    return
                }
                let raw = pan ? (live ? original.panned(t) : old ?? original) : original
                let result: Frame, ms: Double, fallback: Bool
                let pair: StudioGPU.Pair?
                if metal {
                    guard let gpu else { failed("Metal unavailable. Choose a CPU mode."); return }
                    do {
                        let comparison = try gpu.compare(raw, sigma:s, passes:count)
                        pair = comparison
                        result = comparison.smooth.image
                        ms = comparison.smooth.wallMS
                        fallback = false
                    } catch {
                        NSLog("Smooth GPU failed: %@", String(describing:error))
                        failed("GPU render failed. Choose a CPU mode or try another photo.")
                        return
                    }
                } else {
                    guard let cpu = raw.render(s,path,count) else {
                        failed("Couldn’t render this image. Try a different photo.")
                        return
                    }
                    (result, ms, fallback) = cpu
                    pair = nil
                }
                let a = raw.image, b = result.image, apple = pair?.apple.image.image
                let timing = pair.map { (smooth:$0.smooth.gpuMS, apple:$0.apple.gpuMS, wall:$0.apple.wallMS) }
                DispatchQueue.main.async {
                    guard let self, self.version == id else { return }
                    if pan { self.photo = original }
                    self.original = a; self.output = b; self.frame = raw
                    self.elapsed = ms; self.reran = fallback
                    self.gpuTimes = timing; self.appleImage = apple
                    if live {
                        let delay = max(0, 1.0/30 - (CACurrentMediaTime() - now))
                        DispatchQueue.main.asyncAfter(deadline:.now()+delay) {
                            if self.version == id && self.playing { self.start() }
                        }
                    }
                }
                if live { return }
                guard let (ref, duration, _) = raw.render(s,3,metal ? 1 : count) else {
                    DispatchQueue.main.async { if self?.version == id { self?.error = "Reference render failed." } }
                    return
                }
                let (map,n,maximum) = result.difference(ref)
                let image = ref.image
                DispatchQueue.main.async {
                    guard let self, self.version == id else { return }
                    self.gaussian = image; self.delta = map; self.reference = duration
                    self.different = n; self.peak = maximum
                }
            }
        }
        item = job; worker.async(execute:job)
    }
    func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let u = panel.url else { return }
        guard let im = Frame.load(u,thumbnail:true) else { error = "Choose a readable image at least 2 × 2 pixels."; return }
        let p = Sample(id:"custom",name:u.deletingPathExtension().lastPathComponent,url:u,thumb:im.image)
        if samples.last?.id == "custom" { samples[samples.count-1] = p } else { samples.append(p) }
        choose(samples.count-1)
    }
    func save() {
        guard let image = output else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "HyperBlur-\(sample.name)-\(sigma).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if !writePNG(image,url) { error = "Couldn’t write the PNG." }
    }
}
