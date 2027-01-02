import Foundation
import MetalKit

func checkLayers(_ gpu: Engine, _ tune: Bool) {
  var methods = ["borrow", "compact", "balanced", "shared", "fast", "clear"]
  #if PRIOR
    methods += ["prior", "priorShared"]
  #endif
  if tune {
    methods = ["shared", "sharedOver", "fast", "fastOver", "trimOver", "trimFastOver"]
    #if PRIOR
      methods += ["prior", "priorShared", "priorSharedOver"]
    #endif
  }
  for (w, h) in [(1920, 1080), (2732, 2048)] {
    let stack = Stack(gpu, w, h)
    let plans = methods.map(stack.make)
    let dst = gpu.texture(w, h)
    let read = gpu.texture(w, h, shared: true)
    var samples = [[Double]](repeating: [], count: plans.count)
    let n = plans.count
    for t in 0..<10 * n {
      autoreleasepool {
        for j in 0..<n {
          let k = (j + t) % n
          let ms = gpu.timed { stack.draw($0, plans[k], t * 7, dst) }
          if t >= 2 * n { samples[k].append(ms) }
        }
      }
    }
    for (i, key) in methods.enumerated() {
      print("timing,\(w),\(h),\(key)," + samples[i].map(number).joined(separator: ","))
    }
    for t in [22, 298, 433] {
      var ref = [UInt8]()
      for key
        in (tune
        ? [
          "shared", "sharedOver", "fast", "fastOver", "trimOver", "trimFastOver", "prior",
          "priorShared", "priorSharedOver",
        ]
        : ["balanced", "shared", "fast", "borrow", "compact", "prior", "priorShared"])
      {
        guard let i = methods.firstIndex(of: key) else { continue }
        _ = gpu.timed { stack.draw($0, plans[i], t, read) }
        var a = [UInt8](repeating: 0, count: w * h * 4)
        a.withUnsafeMutableBytes {
          read.getBytes(
            $0.baseAddress!, bytesPerRow: 4 * w, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        }
        if key == "balanced" || key == "prior" || (tune && key == "shared") {
          ref = a
          continue
        }
        var sum = 0
        var peak = 0
        for j in a.indices {
          let d = abs(Int(a[j]) - Int(ref[j]))
          sum += d
          peak = max(peak, d)
        }
        print("difference,\(w),\(t),\(key),\(number(Double(sum)/Double(w*h*3))),\(peak)")
      }
    }
    fflush(stdout)
  }
  print("done")
}

#if os(iOS)
  import UIKit
  final class LayersController: UIViewController, MTKViewDelegate {
    let gpu = Engine()
    lazy var canvas = MTKView(frame: .zero, device: gpu.device)
    let mode = CommandLine.arguments[1]
    let slots = DispatchSemaphore(value: 3)
    var stack: Stack!
    var plans = [String: Stack.Plan]()
    var count = 0
    var methods = [String]()
    var block = 0
    override var prefersStatusBarHidden: Bool { true }
    override func viewDidLoad() {
      super.viewDidLoad()
      canvas.frame = view.bounds
      canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      canvas.framebufferOnly = false
      canvas.preferredFramesPerSecond = 60
      view.addSubview(canvas)
      let cmd = Array(CommandLine.arguments.dropFirst(2))
      methods =
        cmd.isEmpty
        ? [
          "clear", "prior", "priorShared", "fast", "shared", "shared", "fast", "priorShared",
          "prior", "clear",
        ] : cmd
      block = mode == "sustain" ? 2400 : mode == "profile" ? 3600 : 180
      canvas.delegate = self
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
      let ix = count / block
      guard ix < methods.count, slots.wait(timeout: .now()) == .success else { return }
      guard let d = view.currentDrawable, let cmd = gpu.queue.makeCommandBuffer() else {
        slots.signal()
        return
      }
      if stack == nil {
        stack = Stack(gpu, d.texture.width, d.texture.height)
        for name in Set(methods) { plans[name] = stack.make(name) }
        print("device,\(gpu.device.name),\(stack.w),\(stack.h),\(mode),\(block)")
        fflush(stdout)
      }
      precondition(d.texture.width == stack.w && d.texture.height == stack.h)
      let name = methods[ix]
      let n = count % block
      cmd.label = name
      let start = Date().timeIntervalSince1970
      stack.draw(cmd, plans[name]!, n, d.texture)
      count += 1
      let last = count == methods.count * block
      let thermal = ProcessInfo.processInfo.thermalState.rawValue
      d.addPresentedHandler { drawable in
        print("present,\(ix),\(n),\(drawable.presentedTime)")
        if last {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            print("done")
            fflush(stdout)
            exit(0)
          }
        }
      }
      cmd.addCompletedHandler { [slots] c in
        precondition(c.status == .completed)
        print("frame,\(ix),\(name),\(n),\(start),\(c.gpuStartTime),\(c.gpuEndTime),\(thermal)")
        if n % 60 == 0 { fflush(stdout) }
        slots.signal()
      }
      cmd.present(d)
      cmd.commit()
    }
  }
#endif
