import Foundation
import Metal

let args = CommandLine.arguments
let device = MTLCreateSystemDefaultDevice()!
let queue = device.makeCommandQueue()!
let library = try device.makeLibrary(URL: URL(fileURLWithPath: args[1]))
let smooth = try HyperBlurSmooth(queue: queue, library: library)

func texture(_ w: Int, _ h: Int, _ format: MTLPixelFormat = .rgba8Unorm,
             _ usage: MTLTextureUsage = [.shaderRead, .renderTarget]) -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
    d.storageMode = .shared
    d.usage = usage
    return device.makeTexture(descriptor: d)!
}

func render(_ src: MTLTexture, _ dst: MTLTexture, _ sigma: Int, _ data: Data) throws -> Data {
    let region = MTLRegionMake2D(0, 0, src.width, src.height)
    let stride = src.width * 4
    precondition(data.count == stride * src.height)
    data.withUnsafeBytes { src.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: stride) }
    let cb = queue.makeCommandBuffer()!
    try smooth.encode(source: src, destination: dst, sigma: sigma, into: cb)
    cb.commit()
    cb.waitUntilCompleted()
    if let error = cb.error { throw error }
    var result = Data(count: data.count)
    result.withUnsafeMutableBytes {
        dst.getBytes($0.baseAddress!, bytesPerRow: stride, from: region, mipmapLevel: 0)
    }
    return result
}

if args.count == 5 {
    let w = Int(args[2])!, h = Int(args[3])!, s = Int(args[4])!
    let data = FileHandle.standardInput.readDataToEndOfFile()
    let bytes = try render(texture(w,h), texture(w,h), s, data)
    FileHandle.standardOutput.write(bytes)
    exit(0)
}

func reject(_ from: MTLTexture, _ to: MTLTexture, _ s: Int, _ q: MTLCommandQueue = queue) throws {
    do {
        try smooth.encode(source: from, destination: to, sigma: s, into: q.makeCommandBuffer()!)
        fatalError("Invalid input accepted")
    } catch HyperBlurSmooth.Failure.invalidSigma where !HyperBlurSmooth.strengths.contains(s) {
    } catch HyperBlurSmooth.Failure.invalidCommandBuffer where q !== queue {
    } catch HyperBlurSmooth.Failure.invalidTexture where s == 64 && q === queue {}
}
let a = texture(63,31), b = texture(63,31)
try reject(a, a, 64)
try reject(a, texture(63,30), 64)
try reject(a, texture(63,31,.bgra8Unorm), 64)
try reject(a, texture(63,31,.rgba8Unorm,.shaderRead), 64)
try reject(a, b, 31)
try reject(a, b, 64, device.makeCommandQueue()!)

for (w,h) in [(2,2), (63,31), (127,259), (1919,1079)] {
    let src = texture(w,h), dst = texture(w,h)
    let bgraIn = texture(w,h,.bgra8Unorm), bgraOut = texture(w,h,.bgra8Unorm)
    for s in [64,48,32,80,96,64] {
        let color = Data(Array(repeating: [UInt8(s),140,34,255], count: w).flatMap { $0 })
        var uniform = Data()
        for _ in 0..<h { uniform.append(color) }
        let dc = try render(src, dst, s, uniform)
        precondition(dc == uniform, "Uniform image changed")
        var step = Data(repeating: 255, count: w*h*4)
        for y in 0..<h {
            for x in 0..<(w/2) {
                step[(y*w+x)*4] = 0
                step[(y*w+x)*4+1] = 20
            }
        }
        let output = try render(src, dst, s, step)
        let alternate = try render(bgraIn, bgraOut, s, step)
        precondition(output == alternate, "Different results by byte order")
        // The image is constant along y. Compare to a direct 1D clamped Gaussian.
        let radius = 5*s
        let kernel = (-radius...radius).map { exp(-0.5 * Double($0*$0) / Double(s*s)) }
        let sum = kernel.reduce(0,+)
        var peak = 0
        for x in 0..<w {
            let value = kernel.dropFirst(max(0, w/2-x+radius)).reduce(0,+) * 255 / sum
            for y in [0,h/2,h-1] {
                let i = 4 * (y*w+x)
                peak = max(peak, abs(Int(output[i]) - Int(value.rounded())))
                precondition(output[i+2] == 255 && output[i+3] == 255)
            }
        }
        precondition(peak <= 2, "Step peak \(peak) at \(w)×\(h) σ\(s)")
    }
}
print("Smooth passed • invalid inputs, reuse, resize, constant colors, clamped steps, alpha and both formats")

// Track the same 513 world pixels around a phase reversal. All have a full
// five-sigma margin, so their reference values stay fixed throughout the pan.
func stripe(_ x: Int) -> UInt8 { ((x & 31) < 16) != (x < 0) ? 255 : 0 }
let width = 2048, height = 64
let source = texture(width,height), target = texture(width,height)
for s in HyperBlurSmooth.strengths {
    let radius = 5*s
    let kernel = (-radius...radius).map { exp(-0.5 * Double($0*$0) / Double(s*s)) }
    let sum = kernel.reduce(0,+)
    var expected = [Int]()
    for x in -256...256 {
        var value = 0.0
        for j in -radius...radius { value += Double(stripe(x+j)) * kernel[j+radius] }
        expected.append(Int((value/sum).rounded()))
    }
    var previous = [Int]()
    var peak = 0, jump = 0
    for shift in -16...16 {
        let center = width/2 + shift
        var row = Data()
        for x in 0..<width {
            let v = stripe(x-center)
            row.append(contentsOf:[v,v,v,255])
        }
        var data = Data()
        for _ in 0..<height { data.append(row) }
        let result = try render(source,target,s,data)
        var errors = [Int]()
        for i in expected.indices {
            let error = Int(result[4*(width*(height/2)+center+i-256)]) - expected[i]
            peak = max(peak,abs(error))
            if !previous.isEmpty { jump = max(jump,abs(error-previous[i])) }
            errors.append(error)
        }
        previous = errors
    }
    print("σ\(s) stripes • peak \(peak) • jump \(jump)")
    precondition(peak <= 2 && jump <= 2)
}
