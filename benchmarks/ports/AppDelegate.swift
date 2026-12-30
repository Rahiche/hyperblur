import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    var results: FlutterMethodChannel?
    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        results = FlutterMethodChannel(name: "org.hyperblur.replay",
                                       binaryMessenger: engineBridge.applicationRegistrar.messenger())
        results?.setMethodCallHandler { call, reply in
            if call.method == "thermal" {
                reply(ProcessInfo.processInfo.thermalState.rawValue)
                return
            }
            if call.method == "fastest" {
                // A ceiling only. The benchmark measures cadence from Flutter frame timings.
                reply(Double(UIScreen.main.maximumFramesPerSecond))
                return
            }
            guard call.method == "done", let json = call.arguments as? String else {
                reply(FlutterMethodNotImplemented)
                return
            }
            do {
                let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("GameLoopResults")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try Data(json.utf8).write(to: dir.appendingPathComponent("flutter.json"), options: .atomic)
                reply(nil)
                UIApplication.shared.open(URL(string: "firebase-game-loop-complete://")!)
            } catch {
                reply(FlutterError(code: "export", message: error.localizedDescription, details: nil))
            }
        }
    }
}
