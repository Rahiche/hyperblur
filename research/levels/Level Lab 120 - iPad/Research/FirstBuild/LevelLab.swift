import MetalKit
import SwiftUI
@main struct ProbeApp: App {
  @State private var status = "Testing image filters"
  var body: some Scene {
    WindowGroup {
      ZStack {
        Color.black.ignoresSafeArea()
        VStack(spacing: 20) {
          Text("LEVEL LAB   /   RESEARCH").font(.caption.bold()).foregroundColor(.mint)
          Text(status).font(.title2.bold()).foregroundColor(.white)
        }
      }.onAppear {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
        DispatchQueue.global(qos:.userInitiated).async {
          do {
            let env = ProcessInfo.processInfo.environment
            let key=env["STUDY"] ?? UUID().uuidString
            let folder=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent(key)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let e=try Engine(MTLCreateSystemDefaultDevice()!)
            try study(e,folder,env)
            DispatchQueue.main.async {status="Test saved"}
          }catch{DispatchQueue.main.async {status=error.localizedDescription}}
        }
      }
    }
  }
}
