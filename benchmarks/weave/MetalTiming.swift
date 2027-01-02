// Only included in the local benchmark executable. Opt in with --metal.
// Observe this process's submissions, with no waits on the render thread.
import Metal
import ObjectiveC.runtime
import QuartzCore

private final class MetalTiming {
  static let shared = MetalTiming()
  private let lock = NSLock()
  private let pending = DispatchGroup()
  var mirrorTime: Int64?
  private var records = [[Int64]]()

  func install(on controller: FlutterViewController) {
    guard ProcessInfo.processInfo.environment["HB_METAL"] == "1" else { return }
    let queue = MTLCreateSystemDefaultDevice()!.makeCommandQueue()!
    let sample = queue.makeCommandBuffer()!
    let cls: AnyClass = type(of: sample)
    let selector = #selector(MTLCommandBuffer.commit)
    let method = class_getInstanceMethod(cls, selector)!
    typealias Commit = @convention(c) (AnyObject, Selector) -> Void
    let submit = unsafeBitCast(method_getImplementation(method), to: Commit.self)
    let timed: @convention(block) (AnyObject) -> Void = { [self] object in
      let buffer = object as! MTLCommandBuffer
      // Flutter FrameTiming uses steady_clock (CLOCK_MONOTONIC_RAW on
      // macOS). Metal reports uptime, which excludes sleep.
      let timestamp = Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000)
      let offset = timestamp - Int64(CACurrentMediaTime() * 1e6)
      let show = Thread.isMainThread ? mirrorTime : nil
      pending.enter()
      buffer.addCompletedHandler { [self] finished in
        var row = [
          timestamp, offset + Int64(finished.gpuStartTime * 1e6),
          offset + Int64(finished.gpuEndTime * 1e6),
        ]
        if let show = show { row.append(show) }
        lock.lock()
        records.append(row)
        lock.unlock()
        pending.leave()
      }
      submit(object, selector)
    }
    // Override only on the concrete command buffer class in this process.
    class_replaceMethod(
      cls, selector, imp_implementationWithBlock(timed), method_getTypeEncoding(method))
    FlutterMethodChannel(name: "weave/timing", binaryMessenger: controller.engine.binaryMessenger)
      .setMethodCallHandler { [self] _, result in
        // Flutter can report rasterFinish before the last Metal completion.
        // Drain asynchronous callbacks only after the measured run.
        pending.notify(queue: .main) { [self] in
          lock.lock()
          let copy = records
          lock.unlock()
          result(copy)
        }
      }
  }
}
