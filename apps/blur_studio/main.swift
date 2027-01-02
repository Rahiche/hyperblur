import SwiftUI

if let i = CommandLine.arguments.firstIndex(of:"--icon") {
    makeIcon(CommandLine.arguments[i+1])
    exit(0)
}
let app = NSApplication.shared
let inspecting = CommandLine.arguments.contains("--inspect") && CommandLine.arguments.last != "--inspect"
app.setActivationPolicy(inspecting ? .prohibited : .regular)
app.appearance = NSAppearance(named:.darkAqua)
guard let dir = Bundle.main.privateFrameworksPath, loadKernels(dir) == 1 else {
    fatalError("Build and open the app bundle to load the native libraries.")
}
let model = Studio(enableGPU: !CommandLine.arguments.contains("--cpu-only"))
let rect = NSScreen.main!.visibleFrame
let w = min(1250,rect.width-60,(rect.height-290)*1.78+375)
let window = NSWindow(contentRect:NSRect(x:0,y:0,width:w,height:min(rect.height-40,(w-380)*9/16+244)),
                      styleMask:[.titled,.resizable,.miniaturizable,.closable],backing:.buffered,defer:false)
window.title = "HyperBlur Studio"
window.titleVisibility = .hidden
window.titlebarAppearsTransparent = true
window.isReleasedWhenClosed = false
window.backgroundColor = NSColor(srgbRed:0.061, green:0.066, blue:0.077, alpha:1)
window.minSize = NSSize(width:1000, height:716)
window.contentView = NSHostingView(rootView:Content(m:model))
window.center()
let menu = NSMenu()
let item = NSMenuItem()
menu.addItem(item)
let sub = NSMenu()
item.submenu = sub
sub.addItem(withTitle:"About HyperBlur Studio",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
sub.addItem(.separator())
sub.addItem(withTitle:"Hide HyperBlur Studio",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
sub.addItem(withTitle:"Quit HyperBlur Studio",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
let file = NSMenuItem()
menu.addItem(file)
file.submenu = NSMenu(title:"Window")
file.submenu?.addItem(withTitle:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
file.submenu?.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
app.mainMenu = menu
let token = NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main) { _ in app.terminate(nil) }
if !inspecting {
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps:true)
}
model.start(model.useGPU ? 5 : 1)
if inspecting, let i = CommandLine.arguments.firstIndex(of:"--inspect") {
    let d = URL(fileURLWithPath:CommandLine.arguments[i+1])
    var step = 0
    Timer.scheduledTimer(withTimeInterval:0.65,repeats:true) { _ in
        if model.error != nil { fatalError(model.error!) }
        if model.output == nil || (!model.playing && model.reference == nil) { return }
        window.contentView?.layoutSubtreeIfNeeded()
        guard let v = window.contentView, let rep = v.bitmapImageRepForCachingDisplay(in:v.bounds) else { fatalError() }
        v.cacheDisplay(in:v.bounds,to:rep)
        try! rep.representation(using:.png,properties:[:])!.write(to:d.appendingPathComponent("step\(step).png"))
        print(step, model.sample.name, model.dimensions, model.playing ? "live" : "different \(model.different) peak \(model.peak)",
              "wall", model.elapsed ?? 0, "reference", model.reference ?? 0)
        if model.useGPU {
            precondition(model.gpuTimes?.smooth != nil && model.gpuTimes?.apple != nil && model.appleImage != nil)
            print("GPU", model.gpuTimes!.smooth!, model.gpuTimes!.apple!, "Apple wall", model.gpuTimes!.wall)
        }
        switch step {
        case 0: model.mode = 2; model.selectTab(2); model.start()
        case 1: model.selectTab(0); model.mode = 0; model.choose(model.samples.firstIndex { $0.id == "kyoto" } ?? 0)
        case 2: model.choose(model.samples.count-1)
        case 3: model.selectTab(1)
        case 4: model.mode = 1; model.sigma = 96; model.choose(1)
        case 5: model.choose(model.samples.count-2)
        case 6: model.mode = 0; model.sigma = 64; model.choose(model.samples.firstIndex { $0.id == "duck" } ?? 0)
        case 7: model.start(5)
        case 8: model.choose(model.samples.firstIndex(where: { $0.id == "rounding" })!)
        case 9:
            precondition(model.different == 0 && !model.reran)
            model.mode = 2
            model.start()
        case 10:
            precondition(model.different == 18 && model.peak == 1)
            if !model.gpuAvailable { exit(0) }
            model.choose(model.samples.firstIndex { $0.id == "duck" } ?? 0)
            model.sigma = 64
            model.selectMode(Studio.smoothMode)
            model.selectTab(Studio.appleTab)
        case 11: model.start(5)
        case 12:
            precondition(model.passes == 5 && model.peak <= 2)
            model.nativeSize = true
            model.selectTab(1)
        case 13:
            model.selectTab(Studio.appleTab)
            model.choose(model.samples.firstIndex { $0.id == "stripes" }!)
        case 14:
            precondition(model.playing && model.tab == Studio.appleTab)
            model.selectTab(1)
        case 15:
            precondition(!model.playing && model.peak <= 2)
            model.sigma = 32
            model.choose(model.samples.firstIndex { $0.id == "motion" }!)
            model.selectTab(Studio.appleTab)
        case 16:
            precondition(model.playing && model.useGPU && model.sigma == 32)
            model.selectTab(2)
        case 17:
            precondition(model.peak <= 2)
            model.selectMode(0)
        case 18:
            precondition(!model.useGPU && model.gpuTimes == nil && model.appleImage == nil)
            model.choose(model.samples.firstIndex { $0.id == "kyoto" } ?? 0)
            model.sigma = 64
            model.selectMode(Studio.smoothMode)
            model.selectTab(Studio.appleTab)
        case 19: model.toggleMotion()
        case 20:
            precondition(model.playing && model.canPan && model.clock > 0)
            model.selectTab(1)
        case 21:
            precondition(!model.playing && model.peak <= 2)
            exit(0)
        default: exit(0)
        }
        step += 1
    }
}
app.run()
