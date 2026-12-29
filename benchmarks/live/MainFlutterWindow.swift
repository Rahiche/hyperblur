import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  // The 4K study uses a full-size backing store, even on a smaller screen.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    if ProcessInfo.processInfo.environment["HB_ACTION"] == "play" {
      return super.constrainFrameRect(frameRect, to: screen)
    }
    return frameRect
  }

  override func awakeFromNib() {
    let controller = FlutterViewController()
    contentViewController = controller
    RegisterGeneratedPlugins(registry: controller)
    super.awakeFromNib()
    isRestorable = false
    title = "HyperBlur  •  Glass in Motion"
    let pixels = Double(ProcessInfo.processInfo.environment["HB_WIDTH"] ?? "1920") ?? 1920
    // Restoration may run after awakeFromNib. Resize once it has finished.
    let resize = { [weak self] in
      guard let window = self else { return }
      let scale = window.backingScaleFactor
      window.setContentSize(NSSize(width: pixels / scale, height: pixels * 9 / 16 / scale))
      window.center()
    }
    resize()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: resize)
  }
}
