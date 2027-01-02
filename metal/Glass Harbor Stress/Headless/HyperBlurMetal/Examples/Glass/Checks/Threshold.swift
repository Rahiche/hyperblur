import Foundation
import HyperBlurMetal
import Metal
import MetalPerformanceShaders

/// Headless test of independent Light Run sources followed by a single glass pass.
/// One matching sequence per method. A whole frame uses one command buffer.
@main struct Threshold {
  static func main() throws {
    let args = CommandLine.arguments
    guard args.count >= 7, let w = Int(args[1]), let h = Int(args[2]),
      let strength = Float(args[3]), let rounds = Int(args[4]), let steps = Int(args[5])
    else {
      print("Usage: threshold WIDTH HEIGHT SIGMA ROUNDS STEPS LAYERS ...")
      return
    }
    let loads = args.dropFirst(6).map { Int($0)! }
    guard let gpu = MTLCreateSystemDefaultDevice(), let queue = gpu.makeCommandQueue() else {
      throw HyperBlurError.unsupportedDevice
    }
    let source =
      try String(contentsOfFile: "App/Glass.metal", encoding: .utf8) + """

        // The filtered images contribute equally to a single moving reflection.
        // Blend in a ping-pong texture pair, retaining only the last sharp layer.
        kernel void reflectLayer(texture2d<half,access::read> previous [[texture(0)]],
                                 texture2d<half,access::read> next [[texture(1)]],
                                 texture2d<half,access::write> dst [[texture(2)]],
                                 constant float &weight [[buffer(0)]],
                                 uint2 p [[thread_position_in_grid]]) {
          if(p.x<dst.get_width() && p.y<dst.get_height())
              dst.write(mix(previous.read(p),next.read(p),half(weight)),p);
        }
        """
    let lib = try gpu.makeLibrary(source: source, options: nil)
    let track = try Track(device: gpu, library: lib)
    let composite = try gpu.makeComputePipelineState(
      function: lib.makeFunction(name: "reflectLayer")!)
    let engine = try HyperBlur(device: gpu)
    let plan = try engine.plan(width: w, height: h, strength: strength)
    let mps = MPSImageGaussianBlur(device: gpu, sigma: strength)
    mps.edgeMode = .clamp
    func texture(_ width: Int, _ height: Int, shared: Bool = false) throws -> MTLTexture {
      let d = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
      d.usage = [.shaderRead, .shaderWrite, .renderTarget]
      d.storageMode = shared ? .shared : .private
      guard let t = gpu.makeTexture(descriptor: d) else { throw HyperBlurError.allocation }
      return t
    }
    let target = try texture(1920, 1080)
    let input = try texture(w, h)
    let output = try texture(w, h)
    let reflections = try [texture(w, h), texture(w, h)]
    let hud = try texture(1, 1, shared: true)
    var empty: UInt32 = 0
    hud.replace(
      region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &empty, bytesPerRow: 4)
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = target
    pass.colorAttachments[0].loadAction = .dontCare
    pass.colorAttachments[0].storeAction = .store
    let field = Field()
    let thermal = ProcessInfo.processInfo
    print("width,height,strength,layers,round,order,step,method,scene_t,gpu_ms,wall_ms,thermal")
    for n in loads {
      for r in -1..<rounds {
        for order in 0..<2 {
          let apple = (r + order).isMultiple(of: 2)
          for k in 0..<(r < 0 ? 12 : steps) {
            try autoreleasepool {
              let t = 2 + Double(steps * r + k) / 120
              let start = thermal.systemUptime
              guard let cmd = queue.makeCommandBuffer() else { throw HyperBlurError.encoder }
              for layer in 0..<n {
                let scene = t + Double(n - 1 - layer) * 0.371
                try track.generate(input, on: cmd, at: scene)
                let dest = layer == 0 ? reflections[0] : output
                if apple {
                  mps.encode(commandBuffer: cmd, sourceTexture: input, destinationTexture: dest)
                } else {
                  try plan.encode(cmd, from: input, to: dest)
                }
                if layer > 0 {
                  guard let enc = cmd.makeComputeCommandEncoder() else {
                    throw HyperBlurError.encoder
                  }
                  enc.setComputePipelineState(composite)
                  enc.setTexture(reflections[(layer - 1) % 2], index: 0)
                  enc.setTexture(output, index: 1)
                  enc.setTexture(reflections[layer % 2], index: 2)
                  var weight = Float(1) / Float(layer + 1)
                  enc.setBytes(&weight, length: 4, index: 0)
                  enc.dispatchThreadgroups(
                    MTLSize(width: (w + 15) / 16, height: (h + 7) / 8, depth: 1),
                    threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
                  enc.endEncoding()
                }
              }
              try track.compose(
                pass, on: cmd, source: input, output: reflections[(n - 1) % 2], hud: hud,
                drops: field.layout(t * 3.2, SIMD2(1920, 1080)))
              cmd.commit()
              cmd.waitUntilCompleted()
              let end = thermal.systemUptime
              guard cmd.status == .completed else { throw cmd.error ?? HyperBlurError.encoder }
              let ms = (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
              guard ms.isFinite && ms > 0 else { throw HyperBlurError.encoder }
              if r >= 0 {
                print(
                  "\(w),\(h),\(strength),\(n),\(r),\(order),\(k),\(apple ? "MPS":"HyperBlur"),\(t),\(ms),\((end-start)*1000),\(thermal.thermalState.rawValue)"
                )
              }
            }
          }
        }
        fflush(stdout)
      }
    }
  }
}
