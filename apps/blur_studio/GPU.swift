import Foundation
import Metal
import MetalPerformanceShaders

/// Studio owns CPU frames for its image inspector. Keep both GPU filters on the
/// same input and the same output texture and report their GPU clocks separately
/// from the synchronous time to get a new CPU image.
final class StudioGPU {
    struct Measurement {
        let image: Frame
        let gpuMS: Double?
        let wallMS: Double
    }
    struct Pair {
        let smooth: Measurement
        let apple: Measurement
    }
    private struct Sample {
        let gpu: Double?
        let wall: Double
    }
    private enum Failure: Error { case unavailable, render }
    private let queue: MTLCommandQueue
    private let smooth: HyperBlurSmooth
    private var filters: [Int: MPSImageGaussianBlur] = [:]
    private var surfaces: (input: MTLTexture, output: MTLTexture)?

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.hasUnifiedMemory,
              MPSSupportsMTLDevice(device), let q = device.makeCommandQueue(),
              let url = Bundle.main.url(forResource:"HyperBlurSmooth", withExtension:"metallib") else {
            throw Failure.unavailable
        }
        queue = q
        smooth = try HyperBlurSmooth(queue: q, library: device.makeLibrary(URL: url))
    }

    // Called only on Studio's serial render worker.
    func compare(_ frame: Frame, sigma: Int, passes: Int) throws -> Pair {
        let w = frame.w, h = frame.h
        if surfaces?.input.width != w || surfaces?.input.height != h {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm, width:w, height:h, mipmapped:false)
            d.storageMode = .shared
            d.usage = .shaderRead
            guard let input = queue.device.makeTexture(descriptor:d) else { throw Failure.unavailable }
            d.usage = [.renderTarget, .shaderRead, .shaderWrite]
            guard let output = queue.device.makeTexture(descriptor:d) else { throw Failure.unavailable }
            surfaces = (input,output)
        }
        guard let (input,output) = surfaces else { throw Failure.unavailable }
        if filters[sigma] == nil {
            let apple = MPSImageGaussianBlur(device:queue.device, sigma:Float(sigma))
            apple.edgeMode = .clamp
            filters[sigma] = apple
        }
        guard let apple = filters[sigma] else { throw Failure.unavailable }
        let region = MTLRegionMake2D(0,0,w,h)
        func pass(_ useApple: Bool, _ result: inout Frame) throws -> Sample {
            let start = DispatchTime.now().uptimeNanoseconds
            frame.bytes.withUnsafeBytes {
                input.replace(region:region, mipmapLevel:0, withBytes:$0.baseAddress!, bytesPerRow:w*4)
            }
            guard let cb = queue.makeCommandBuffer() else { throw Failure.unavailable }
            if useApple {
                apple.encode(commandBuffer:cb, sourceTexture:input, destinationTexture:output)
            } else {
                try smooth.encode(source:input, destination:output, sigma:sigma, into:cb)
            }
            cb.commit()
            cb.waitUntilCompleted()
            guard cb.status == .completed else { throw cb.error ?? Failure.render }
            result.bytes.withUnsafeMutableBytes {
                output.getBytes($0.baseAddress!, bytesPerRow:w*4, from:region, mipmapLevel:0)
            }
            let wall = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            let duration = (cb.gpuEndTime - cb.gpuStartTime) * 1000
            return Sample(gpu:duration > 0 ? duration : nil, wall:wall)
        }
        var a = Frame(w,h), b = Frame(w,h)
        var first = [Sample](), second = [Sample]()
        if passes > 1 {
            _ = try pass(false, &a)
            _ = try pass(true, &b)
        }
        for i in 0..<passes {
            if i.isMultiple(of:2) {
                first.append(try pass(false, &a))
                second.append(try pass(true, &b))
            } else {
                second.append(try pass(true, &b))
                first.append(try pass(false, &a))
            }
        }
        func summary(_ samples: [Sample], _ image: Frame) -> Measurement {
            let gpu = samples.compactMap(\.gpu).sorted()
            return Measurement(image:image, gpuMS:gpu.count == passes ? gpu[passes/2] : nil,
                               wallMS:samples.map(\.wall).sorted()[passes/2])
        }
        return Pair(smooth:summary(first,a), apple:summary(second,b))
    }
}
