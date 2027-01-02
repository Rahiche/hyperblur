import Foundation

#if os(iOS)
  import UIKit

  @main
  final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(
      _ application: UIApplication,
      didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
      let win = UIWindow(frame: UIScreen.main.bounds)
      window = win
      let mode = CommandLine.arguments.dropFirst().first ?? "demo"
      if ["sustain", "profile", "panels"].contains(mode) {
        win.rootViewController = LayersController()
      } else if [
        "layercheck", "tune", "bench", "quick", "quality", "pilot", "race", "audit", "repeat",
        "ablate",
        "confirm",
        "motion", "retake", "matched", "systems", "trial", "detail", "rerun", "direct", "back",
        "inspect", "borrow", "reverse", "proof", "drift",
      ].contains(mode) {
        let vc = UIViewController()
        vc.view.backgroundColor = .systemIndigo
        let label = UILabel(frame: win.bounds)
        label.text = "Fold Lab   •   Measuring GPU time…"
        label.textAlignment = .center
        label.textColor = .white
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        vc.view.addSubview(label)
        win.rootViewController = vc
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1) {
          benchmark(mode)
          fflush(stdout)
          exit(0)
        }
      } else {
        win.rootViewController = LabController()
      }
      win.makeKeyAndVisible()
      return true
    }
  }
#else
  @main
  struct App {
    static func main() { benchmark(CommandLine.arguments.dropFirst().first ?? "bench") }
  }
#endif
