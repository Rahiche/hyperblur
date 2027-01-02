import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
  var window: NSWindow?
  var studio: Studio?
  func applicationDidFinishLaunching(_ notification: Notification) {
    do {
      let model = try Studio(GPU())
      studio = model
      let menu = NSMenu()
      let head = menu.addItem(withTitle: "HyperBlur", action: nil, keyEquivalent: "")
      let commands = NSMenu()
      commands.addItem(
        withTitle: "About HyperBlur",
        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
      commands.addItem(.separator())
      commands.addItem(
        withTitle: "Hide HyperBlur", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
      commands.addItem(
        withTitle: "Quit HyperBlur", action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q")
      head.submenu = commands
      let file = menu.addItem(withTitle: "File", action: nil, keyEquivalent: "")
      file.submenu = NSMenu(title: "File")
      file.submenu?.addItem(
        withTitle: "Open Image…", action: #selector(openPhoto), keyEquivalent: "o")
      file.submenu?.addItem(withTitle: "Export PNG…", action: #selector(save), keyEquivalent: "s")
      file.submenu?.addItem(withTitle: "Run Benchmark", action: #selector(run), keyEquivalent: "r")
      file.submenu?.addItem(.separator())
      file.submenu?.addItem(
        withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
      NSApp.mainMenu = menu
      let content = NSHostingView(rootView: StudioView(model: model))
      let win = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1160, height: 710),
        styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered,
        defer: false)
      win.appearance = NSAppearance(named: .darkAqua)
      win.title = "HyperBlur"
      win.titleVisibility = .hidden
      win.titlebarAppearsTransparent = true
      win.backgroundColor = NSColor(srgbRed: 0.075, green: 0.077, blue: 0.097, alpha: 1)
      win.isReleasedWhenClosed = false
      win.contentView = content
      win.setContentSize(NSSize(width: 1160, height: 710))
      win.contentMinSize = NSSize(width: 1050, height: 665)
      window = win
      win.center()
      win.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    } catch {
      NSAlert(error: error).runModal()
      NSApp.terminate(nil)
    }
  }
  @objc func openPhoto() { studio?.openImage() }
  @objc func run() { studio?.run() }
  @objc func save() { if studio?.busy == false { studio?.save(csv: false) } }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let args = CommandLine.arguments
do {
  if let flag = args.dropFirst().first, flag.hasPrefix("--") {
    if flag == "--test" {
      try smokeTest(GPU())
      exit(0)
    }
    guard args.count >= 3 else { throw Failure.invalidArgument }
    let url = URL(fileURLWithPath: args[2])
    if flag == "--icons" {
      try icons(url)
    } else {
      let gpu = try GPU()
      switch flag {
      case "--quality": try quality(gpu, url)
      case "--preview": try preview(gpu, url)
      case "--bench", "--controls", "--variants", "--serial", "--stream":
        let seed = args.count > 3 ? UInt64(args[3]) : 731
        guard let seed else { throw Failure.invalidArgument }
        try benchmark(gpu, url, seed: seed, mode: String(flag.dropFirst(2)))
      default: throw Failure.invalidArgument
      }
    }
  } else {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.setActivationPolicy(.regular)
    application.delegate = delegate
    application.run()
  }
} catch {
  fputs("HyperBlur failed. \(error)\n", stderr)
  exit(1)
}
