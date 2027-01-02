import Foundation
import Metal

/// Full-frame Gaussian approximation for opaque, display-encoded RGBA8 or BGRA8.
/// Use one instance per serial submission stream on a single command queue.
/// Encode and commit in order. The encoder never waits for the GPU or reads back.
public final class HyperBlurSmooth {
    public enum Failure: Error {
        case unsupportedDevice, missingShader(String), invalidSigma, invalidTexture, invalidCommandBuffer
        case allocation, encoding
    }

    public static let strengths = [32, 48, 64, 80, 96]
    private let queue: MTLCommandQueue
    private let fine, coarse, join, horizontal, vertical: MTLComputePipelineState
    private let rgba, bgra: MTLRenderPipelineState
    private var grid: Grid?
    private var weights: [SIMD2<Float>] = []
    private var strength = 0

    public init(queue: MTLCommandQueue, library: MTLLibrary) throws {
        let device = queue.device
        guard device.supportsFamily(.apple7), library.device === device else {
            throw Failure.unsupportedDevice
        }
        self.queue = queue
        func function(_ name: String) throws -> MTLFunction {
            guard let fn = library.makeFunction(name: name) else { throw Failure.missingShader(name) }
            return fn
        }
        func pipeline(_ name: String) throws -> MTLComputePipelineState {
            try device.makeComputePipelineState(function: function(name))
        }
        fine = try pipeline("hbSmooth16")
        coarse = try pipeline("hbSmooth32")
        guard fine.threadExecutionWidth == 32, coarse.threadExecutionWidth == 32 else {
            throw Failure.unsupportedDevice
        }
        join = try pipeline("hbSmoothJoin")
        horizontal = try pipeline("hbSmoothX")
        vertical = try pipeline("hbSmoothY")
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = try function("hbSmoothCover")
        desc.fragmentFunction = try function("hbSmoothExpand")
        desc.colorAttachments[0].pixelFormat = .rgba8Unorm
        rgba = try device.makeRenderPipelineState(descriptor: desc)
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        bgra = try device.makeRenderPipelineState(descriptor: desc)
    }

    private struct Grid {
        let width, height, pitch: Int
        let tiles, corners, rows, knots: MTLTexture

        init(device: MTLDevice, width: Int, height: Int, pitch: Int) throws {
            self.width = width
            self.height = height
            self.pitch = pitch
            func texture(_ w: Int, _ h: Int) throws -> MTLTexture {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                                 width: w, height: h, mipmapped: false)
                d.storageMode = .private
                d.usage = [.shaderRead, .shaderWrite]
                guard let tex = device.makeTexture(descriptor: d) else { throw Failure.allocation }
                return tex
            }
            let step = pitch / 2
            let x = (width + pitch - 1) / pitch, y = (height + pitch - 1) / pitch
            let w = (width + step - 1) / step + 1, h = (height + step - 1) / step + 1
            tiles = try texture(2 * x + 4, 2 * y + 4)
            corners = try texture(x + 3, y + 3)
            rows = try texture(w, y + 3)
            knots = try texture(w, h)
        }
    }

    private static func taps(_ sigma: Int, pitch: Int) -> [SIMD2<Float>] {
        // Remove the approximate variance of reduction and linear expansion.
        let step = pitch / 2
        let variance = Double(sigma * sigma) - Double(2 * pitch * pitch + 4 + 2 * step * step) / 12
        let radius = Int(ceil(4.25 * sqrt(variance) / Double(pitch)))
        var table: [SIMD2<Float>] = []
        for phase in [0.0, 0.5] {
            func g(_ i: Int) -> Double {
                let x = Double(pitch) * (Double(i) - phase)
                return exp(-0.5 * x * x / variance)
            }
            var sum = 0.0
            let start = table.count
            for j in 0...radius {
                let i = 2 * j - radius
                let a = g(i), b = g(i + 1)
                table.append(SIMD2(Float(Double(i) + 0.5 + b / (a + b)), Float(a + b)))
                sum += a + b
            }
            for j in start..<table.count { table[j].y = Float(Double(table[j].y) / sum) }
        }
        return table
    }

    /// Source and destination must be distinct, non-overlapping 2D textures of
    /// equal size and format. The destination needs render-target usage.
    /// Use a fresh retaining command buffer. Discard it if encoding fails.
    public func encode(source: MTLTexture, destination: MTLTexture, sigma: Int,
                       into buffer: MTLCommandBuffer) throws {
        guard Self.strengths.contains(sigma) else { throw Failure.invalidSigma }
        guard buffer.commandQueue === queue, buffer.retainedReferences,
              buffer.status == .notEnqueued || buffer.status == .enqueued else {
            throw Failure.invalidCommandBuffer
        }
        let w = source.width, h = source.height
        guard source !== destination, source.device === queue.device, destination.device === queue.device,
              source.textureType == .type2D, destination.textureType == .type2D,
              destination.width == w, destination.height == h,
              source.pixelFormat == destination.pixelFormat,
              source.pixelFormat == .rgba8Unorm || source.pixelFormat == .bgra8Unorm,
              !source.isFramebufferOnly, source.storageMode != .memoryless, destination.storageMode != .memoryless,
              source.usage.isEmpty || source.usage.contains(.shaderRead),
              destination.usage.isEmpty || destination.usage.contains(.renderTarget) else {
            throw Failure.invalidTexture
        }
        let pitch = sigma == 32 ? 16 : 32
        if grid?.width != w || grid?.height != h || grid?.pitch != pitch {
            grid = try Grid(device: queue.device, width: w, height: h, pitch: pitch)
        }
        guard let grid else { throw Failure.allocation }
        if strength != sigma {
            weights = Self.taps(sigma, pitch: pitch)
            strength = sigma
        }

        guard let compute = buffer.makeComputeCommandEncoder() else { throw Failure.encoding }
        compute.label = "HyperBlur Smooth • project and filter"
        compute.setComputePipelineState(pitch == 16 ? fine : coarse)
        compute.setTexture(source, index: 0)
        compute.setTexture(grid.tiles, index: 1)
        compute.dispatchThreadgroups(MTLSize(width: grid.tiles.width / 2, height: grid.tiles.height / 2, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        func dispatch(_ state: MTLComputePipelineState, _ input: MTLTexture, _ output: MTLTexture) {
            compute.setComputePipelineState(state)
            compute.setTexture(input, index: 0)
            compute.setTexture(output, index: 1)
            compute.dispatchThreads(MTLSize(width: output.width, height: output.height, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
        }
        dispatch(join, grid.tiles, grid.corners)
        weights.withUnsafeBytes { compute.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        var count = Int32(weights.count / 2)
        compute.setBytes(&count, length: MemoryLayout<Int32>.size, index: 1)
        dispatch(horizontal, grid.corners, grid.rows)
        dispatch(vertical, grid.rows, grid.knots)
        compute.endEncoding()

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = destination
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let draw = buffer.makeRenderCommandEncoder(descriptor: pass) else { throw Failure.encoding }
        draw.label = "HyperBlur Smooth • expand"
        draw.setRenderPipelineState(destination.pixelFormat == .rgba8Unorm ? rgba : bgra)
        draw.setFragmentTexture(grid.knots, index: 0)
        var inverseStep = 2 / Float(pitch)
        draw.setFragmentBytes(&inverseStep, length: MemoryLayout<Float>.size, index: 0)
        draw.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        draw.endEncoding()
    }
}
