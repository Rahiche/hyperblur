import Foundation
import HyperBlurMetal
import Metal
import MetalPerformanceShaders

/// Offscreen 120 Hz motion export or sequential throughput check. No drawable,
/// refresh pacer or onscreen meters. Machine-readable data goes to stdout.
@main struct Speed {
  static func main() throws {
    let args = CommandLine.arguments
    guard let gpu = MTLCreateSystemDefaultDevice(), let queue = gpu.makeCommandQueue() else {
      throw HyperBlurError.unsupportedDevice
    }
    let library = try gpu.makeLibrary(
      source: String(contentsOfFile: "App/Glass.metal", encoding: .utf8), options: nil)
    let track = try Track(device: gpu, library: library)
    let engine = try HyperBlur(device: gpu)
    let w = Track.width
    let h = Track.height
    let plan = try engine.plan(width: w, height: h, strength: 32)
    let mps = MPSImageGaussianBlur(device: gpu, sigma: 32)
    mps.edgeMode = .clamp
    func texture(_ width: Int, _ height: Int, shared: Bool) throws -> MTLTexture {
      let d = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
      d.usage = [.shaderRead, .shaderWrite, .renderTarget]
      d.storageMode = shared ? .shared : .private
      guard let t = gpu.makeTexture(descriptor: d) else { throw HyperBlurError.allocation }
      return t
    }
    let export = args.contains("--export")
    let target = try texture(w, h, shared: export)
    let input = try texture(w, h, shared: false)
    let output = try texture(w, h, shared: false)
    let hud = try texture(1, 1, shared: true)
    var empty: UInt32 = 0
    hud.replace(
      region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &empty, bytesPerRow: 4)
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = target
    pass.colorAttachments[0].loadAction = .dontCare
    pass.colorAttachments[0].storeAction = .store
    var field = Field()
    let n = args.contains("--hundred") ? 100 : 24
    if n == 100 { field.reset(100) }
    guard args.count >= 3, let frames = Int(args[1]), frames > 0,
      let start = Double(args[2]), start.isFinite,
      args.dropFirst(3).allSatisfy({ ["--mps", "--hundred", "--export"].contains($0) })
    else {
      FileHandle.standardError.write(
        Data("Usage: Checks/speed.sh FRAMES START_SECONDS [--mps] [--hundred] [--export]\n".utf8))
      exit(2)
    }
    let apple = args.contains("--mps")
    var pixels = Data(count: export ? 4 * w * h : 0)
    var csv = "frame,bubbles,filter,gpu_ms,wall_ms\n"
    for i in (export ? 0 : -60)..<frames {
      try autoreleasepool {
        let clock = ProcessInfo.processInfo.systemUptime
        let t = start + Double(i) / 120
        guard let command = queue.makeCommandBuffer() else { throw HyperBlurError.encoder }
        try track.generate(input, on: command, at: t)
        if apple {
          mps.encode(commandBuffer: command, sourceTexture: input, destinationTexture: output)
        } else {
          try plan.encode(command, from: input, to: output)
        }
        try track.compose(
          pass, on: command, source: input, output: output, hud: hud,
          drops: field.layout(3.2 * t, SIMD2(Float(w), Float(h))))
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw command.error ?? HyperBlurError.encoder }
        if export {
          pixels.withUnsafeMutableBytes {
            target.getBytes(
              $0.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0
            )
          }
          try FileHandle.standardOutput.write(contentsOf: pixels)
        } else if i >= 0 {
          let elapsed = ProcessInfo.processInfo.systemUptime - clock
          let ms = (command.gpuEndTime - command.gpuStartTime) * 1000
          csv += "\(i),\(n),\(apple ? "MPS":"HyperBlur"),\(ms),\(elapsed*1000)\n"
        }
      }
    }
    if !export { print(csv, terminator: "") }
  }
}
