import Foundation
import Metal

enum TileError: Error {
  case incompatibleGPU, allocation, invalidInput, command
}

// A matched native experiment inside the macOS profile runner. No native
// textures or method channels are needed by the Weave package itself.
final class AppleTiles {
  let gpu: MTLDevice
  let queue: MTLCommandQueue
  let w: Int, h: Int, gw: Int, gh: Int
  let input: MTLTexture, frame: MTLTexture, mips: MTLTexture, transient: MTLTexture
  let grid: MTLTexture, knots: MTLTexture, output: MTLTexture
  let paint, expand: MTLRenderPipelineState
  var tiles = [String: MTLRenderPipelineState]()
  var kernels = [String: MTLComputePipelineState]()

  init(width: Int, height: Int, source: String) throws {
    guard let d = MTLCreateSystemDefaultDevice(), d.supportsFamily(.apple7),
      let q = d.makeCommandQueue()
    else { throw TileError.incompatibleGPU }
    gpu = d
    queue = q
    w = width
    h = height
    gw = (width + 31) / 32 + 2
    gh = (height + 31) / 32 + 2
    func texture(
      _ width: Int, _ height: Int, _ usage: MTLTextureUsage, _ mode: MTLStorageMode = .private,
      levels: Int = 1, format: MTLPixelFormat = .rgba8Unorm
    ) throws -> MTLTexture {
      let desc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: format, width: width, height: height, mipmapped: false)
      desc.storageMode = mode
      desc.usage = usage
      desc.mipmapLevelCount = levels
      guard let t = d.makeTexture(descriptor: desc) else { throw TileError.allocation }
      return t
    }
    input = try texture(w, h, .shaderRead, .shared)
    frame = try texture(gw * 32, gh * 32, [.renderTarget, .shaderRead])
    mips = try texture(gw * 32, gh * 32, [.renderTarget, .shaderRead], levels: 5)
    transient = try texture(gw * 32, gh * 32, .renderTarget, .memoryless)
    grid = try texture(gw, gh, [.shaderRead, .shaderWrite], .shared, format: .rgba16Float)
    knots = try texture(gw - 1, gh - 1, [.shaderRead, .shaderWrite], .shared)
    output = try texture(w, h, .renderTarget, .shared)
    let lib = try d.makeLibrary(source: source, options: nil)
    func render(_ frag: String) throws -> MTLRenderPipelineState {
      let desc = MTLRenderPipelineDescriptor()
      desc.vertexFunction = lib.makeFunction(name: "cover")
      desc.fragmentFunction = lib.makeFunction(name: frag)
      desc.colorAttachments[0].pixelFormat = .rgba8Unorm
      return try d.makeRenderPipelineState(descriptor: desc)
    }
    paint = try render("paint")
    expand = try render("expandKnots")
    for name in ["onTile", "manyOnTile"] {
      let desc = MTLTileRenderPipelineDescriptor()
      desc.tileFunction = lib.makeFunction(name: name)!
      desc.threadgroupSizeMatchesTileSize = false
      desc.colorAttachments[0].pixelFormat = .rgba8Unorm
      let state = try d.makeRenderPipelineState(
        tileDescriptor: desc, options: [], reflection: nil)
      guard state.maxTotalThreadsPerThreadgroup >= (name == "onTile" ? 32 : 256)
      else { throw TileError.incompatibleGPU }
      tiles[name] = state
    }
    for name in ["gather", "linearGroup", "pyramid", "corners", "inlineLinear"] {
      let kernel = try d.makeComputePipelineState(function: lib.makeFunction(name: name)!)
      guard kernel.threadExecutionWidth == 32 else { throw TileError.incompatibleGPU }
      kernels[name] = kernel
    }
  }

  func upload(_ bytes: Data) throws {
    guard bytes.count == w * h * 4 else { throw TileError.invalidInput }
    bytes.withUnsafeBytes {
      input.replace(
        region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!,
        bytesPerRow: w * 4)
    }
  }

  func pixels(_ t: MTLTexture) -> Data {
    let stride = t.width * (t.pixelFormat == .rgba16Float ? 8 : 4)
    var data = Data(count: stride * t.height)
    data.withUnsafeMutableBytes {
      t.getBytes(
        $0.baseAddress!, bytesPerRow: stride, from: MTLRegionMake2D(0, 0, t.width, t.height),
        mipmapLevel: 0)
    }
    return data
  }

  func encode(
    _ cmd: MTLCommandBuffer, _ method: String, _ shift: SIMD2<UInt32>, _ full: Bool,
    external: MTLTexture?
  ) throws {
    let memless = method == "onTile" || method == "manyOnTile"
    let tile = method == "tileStore" ? "manyOnTile" : method
    let target = memless ? transient : method == "pyramid" ? mips : frame
    var off = shift
    if method != "inlineLinear" {
      let rp = MTLRenderPassDescriptor()
      rp.colorAttachments[0].texture = target
      rp.colorAttachments[0].loadAction = .dontCare
      rp.colorAttachments[0].storeAction = memless ? .dontCare : .store
      if tile == "manyOnTile" { rp.threadgroupMemoryLength = 128 }
      rp.tileWidth = 32
      rp.tileHeight = 32
      let e = cmd.makeRenderCommandEncoder(descriptor: rp)!
      guard e.tileWidth == 32, e.tileHeight == 32 else { throw TileError.incompatibleGPU }
      e.setRenderPipelineState(paint)
      e.setFragmentTexture(input, index: 0)
      e.setFragmentBytes(&off, length: 8, index: 0)
      e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      if let pipeline = tiles[tile] {
        e.setRenderPipelineState(pipeline)
        if tile == "manyOnTile" { e.setThreadgroupMemoryLength(128, offset: 0, index: 0) }
        e.setTileTexture(grid, index: 0)
        e.dispatchThreadsPerTile(
          tile == "onTile"
            ? MTLSize(width: 8, height: 4, depth: 1) : MTLSize(width: 16, height: 16, depth: 1))
      }
      e.endEncoding()
      if method == "pyramid" {
        let b = cmd.makeBlitCommandEncoder()!
        b.generateMipmaps(for: target)
        b.endEncoding()
      }
    }
    func run(_ name: String, _ a: MTLTexture, _ b: MTLTexture) {
      let c = cmd.makeComputeCommandEncoder()!
      c.setComputePipelineState(kernels[name]!)
      c.setTexture(a, index: 0)
      c.setTexture(b, index: 1)
      let size = MTLSize(width: b.width, height: b.height, depth: 1)
      if name == "inlineLinear" { c.setBytes(&off, length: 8, index: 0) }
      if name == "linearGroup" || name == "gather" || name == "inlineLinear" {
        c.dispatchThreadgroups(size, threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
      } else {
        c.dispatchThreads(size, threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
      }
      c.endEncoding()
    }
    if tiles[tile] == nil { run(method, method == "inlineLinear" ? input : target, grid) }
    run("corners", grid, external ?? knots)
    if full {
      let desc = MTLRenderPassDescriptor()
      desc.colorAttachments[0].texture = output
      desc.colorAttachments[0].loadAction = .dontCare
      desc.colorAttachments[0].storeAction = .store
      let show = cmd.makeRenderCommandEncoder(descriptor: desc)!
      show.setRenderPipelineState(expand)
      show.setFragmentTexture(knots, index: 0)
      show.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
      show.endEncoding()
    }
  }

  func draw(
    _ method: String, _ shift: SIMD2<UInt32>, full: Bool = true, batch: Int = 1,
    external: MTLTexture? = nil
  ) throws -> Double {
    let cmd = queue.makeCommandBuffer()!
    for i in 0..<batch {
      try encode(cmd, method, shift &+ SIMD2(UInt32(i), 0), full, external: external)
    }
    cmd.commit()
    cmd.waitUntilCompleted()
    if let error = cmd.error { throw error }
    guard cmd.status == .completed && cmd.gpuEndTime > cmd.gpuStartTime else {
      throw TileError.command
    }
    return (cmd.gpuEndTime - cmd.gpuStartTime) * 1e6 / Double(batch)
  }
}
