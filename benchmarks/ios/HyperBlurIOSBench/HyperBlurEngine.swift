import UIKit
import Metal
import MetalKit
import MetalPerformanceShaders
import CoreGraphics

struct MetalParams {
    var width: UInt32
    var height: UInt32
    var coarseW: UInt32
    var coarseH: UInt32
    var sigma: Float
    var radius: Int32
    var scale: Int32
    var kawaseOffset: Float
    var time: Float
    var splitX: Float
    var compareMode: Int32
    var sparseMode: Int32
    var isZeroCopy: Int32
    var displayMode: Int32
    var sceneMode: Int32
    var viewportAspect: Float
    var frameIdx: UInt32
    var temporalOn: Int32
    var taaAlpha: Float
    var taaGamma: Float
    var cardRect: SIMD4<Float>
    var dockRect: SIMD4<Float>
}

struct BenchmarkEntry {
    let key: String
    let displayName: String
    let shortName: String
    let sigmaUsed: Float
    let medianMs: Double
    let speedupVsMPS: Double?
}

struct ResolutionBenchmarkResult {
    let label: String
    let width: Int
    let height: Int
    let sigma: Float
    let entries: [BenchmarkEntry]
}

struct FullBenchmarkReport {
    let gpuName: String
    let deviceModel: String
    let systemVersion: String
    let suite4K: ResolutionBenchmarkResult
    let suite1080p: ResolutionBenchmarkResult

    func formattedCompactTable() -> String {
        var lines: [String] = []
        lines.append("HYPERBLUR iOS GPU BENCH [DONE]")
        lines.append("\(gpuName) | iOS \(systemVersion) | Med/40 (+10w)")
        lines.append("Algorithm            4K σ64 (vsMPS)  1080p σ32 (vsMPS)")
        lines.append("------------------------------------------------------")
        for i in 0..<suite4K.entries.count {
            let e4 = suite4K.entries[i]
            let e1 = suite1080p.entries[i]
            let namePad = e4.shortName.padding(toLength: 19, withPad: " ", startingAt: 0)
            let s4: String
            let s1: String
            if let sp4 = e4.speedupVsMPS {
                s4 = String(format: "%5.2fms (%4.1fx)", e4.medianMs, sp4)
            } else {
                s4 = String(format: "%5.2fms (σ=3 )", e4.medianMs)
            }
            if let sp1 = e1.speedupVsMPS {
                s1 = String(format: "%5.2fms (%4.1fx)", e1.medianMs, sp1)
            } else {
                s1 = String(format: "%5.2fms (σ=3 )", e1.medianMs)
            }
            lines.append("\(namePad) \(s4)  \(s1)")
        }
        return lines.joined(separator: "\n")
    }
}

final class HyperBlurIOSEngine {
    let device: MTLDevice
    let queue: MTLCommandQueue

    var procW: Int = 1280
    var procH: Int = 2560

    var photoTex: MTLTexture?
    var srcTex: MTLTexture!
    var algoOutTex: MTLTexture!
    var mip: [MTLTexture] = []
    var mipTmp: [MTLTexture] = []
    var histMip: [MTLTexture] = []
    var histValid: [Bool] = Array(repeating: false, count: 6)
    var frameCounter: UInt32 = 0
    var lastHistorySigma: Float = -1.0

    // Pipelines
    var psoGenPhoto: MTLComputePipelineState!
    var psoGenLive: MTLComputePipelineState!
    var psoCopy: MTLComputePipelineState!
    var psoBoxDown: MTLComputePipelineState!
    var psoKawDown: MTLComputePipelineState!
    var psoKawUp: MTLComputePipelineState!
    var psoBilinH: MTLComputePipelineState!
    var psoBilinV: MTLComputePipelineState!
    var psoCubicUp: MTLComputePipelineState!
    var psoMatrixV2: MTLComputePipelineState!
    var psoDir4: MTLComputePipelineState!
    var psoDir8Simd: MTLComputePipelineState!
    var psoDir8BNRC: MTLComputePipelineState!
    var psoDir16Simd: MTLComputePipelineState!
    var psoDir16BNRC: MTLComputePipelineState!
    var psoDir32Simd: MTLComputePipelineState!
    var psoDir32BNRC: MTLComputePipelineState!
    var psoCoarseFused: MTLComputePipelineState!
    var psoCompose: MTLComputePipelineState!

    // Cached MPS blur
    var cachedMpsSigma: Float = -1
    var cachedMpsBlur: MPSImageGaussianBlur?

    // Live Liquid Glass state
    var simTime: Float = 0.0
    var liveSigma: Float = 44.0
    var viewportAspect: Float = 0.46
    var cardRect = SIMD4<Float>(0.20, 0.24, 0.80, 0.48)
    var dockRect = SIMD4<Float>(0.0, 0.0, 0.0, 0.0)
    var lastLiveBlurMs: Double = 0.04
    var lastLiveTotalMs: Double = 0.50

    init() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let q = dev.makeCommandQueue() else {
            fatalError("Metal device unavailable on this iOS device")
        }
        self.device = dev
        self.queue = q

        compileShaders()
        loadBundledTokyoPhoto()
        allocateProcessingTextures(w: procW, h: procH)
    }

    private func compileShaders() {
        guard let lib = device.makeDefaultLibrary() else {
            fatalError("Failed to load default Metal shader library")
        }
        func makePSO(_ name: String) -> MTLComputePipelineState {
            guard let fn = lib.makeFunction(name: name) else {
                fatalError("Missing Metal function: \(name)")
            }
            do {
                return try device.makeComputePipelineState(function: fn)
            } catch {
                fatalError("Failed to create pipeline state for \(name): \(error)")
            }
        }

        psoGenPhoto = makePSO("gen_photo_scene")
        psoGenLive = makePSO("gen_live_scene")
        psoCopy = makePSO("compute_copy")
        psoBoxDown = makePSO("box_down_2x")
        psoKawDown = makePSO("kawase_down")
        psoKawUp = makePSO("kawase_up")
        psoBilinH = makePSO("bilinear_gaussian_h")
        psoBilinV = makePSO("bilinear_gaussian_v")
        psoCubicUp = makePSO("cubic_bspline_upsample")
        psoMatrixV2 = makePSO("hyperblur_simdgroup_matrix_v2")
        psoDir4 = makePSO("hyperblur_direct_down_4x")
        psoDir8Simd = makePSO("hyperblur_direct_down_8x_simd")
        psoDir8BNRC = makePSO("hyperblur_direct_down_8x_bnrc")
        psoDir16Simd = makePSO("hyperblur_direct_down_16x_simd")
        psoDir16BNRC = makePSO("hyperblur_direct_down_16x_bnrc")
        psoDir32Simd = makePSO("hyperblur_direct_down_32x_simd")
        psoDir32BNRC = makePSO("hyperblur_direct_down_32x_bnrc")
        psoCoarseFused = makePSO("coarse_fused_residual_gaussian")
        psoCompose = makePSO("compose_split_display")
    }

    private func loadBundledTokyoPhoto() {
        guard let url = Bundle.main.url(forResource: "tokyo_neon", withExtension: "jpg"),
              let uiImage = UIImage(contentsOfFile: url.path),
              let cgImage = uiImage.cgImage else {
            NSLog("HYPERBLUR_IOS_BENCH: WARNING tokyo_neon.jpg not found in bundle, falling back to procedural scene")
            return
        }

        let w = cgImage.width
        let h = cgImage.height
        let bytesPerRow = w * 4
        var rawBytes = [UInt8](repeating: 0, count: bytesPerRow * h)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        guard let ctx = CGContext(
            data: &rawBytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return }

        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: w,
            height: h,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: rawBytes, bytesPerRow: bytesPerRow)
        self.photoTex = tex
        NSLog("HYPERBLUR_IOS_BENCH: Loaded tokyo_neon.jpg (%dx%d)", w, h)
    }

    func resetTemporalHistory() {
        for i in 0..<histValid.count { histValid[i] = false }
    }

    private func makePrivateTex(w: Int, h: Int) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: max(1, w),
            height: max(1, h),
            mipmapped: false
        )
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        return device.makeTexture(descriptor: d)!
    }

    func allocateProcessingTextures(w: Int, h: Int) {
        procW = max(64, w)
        procH = max(64, h)
        srcTex = makePrivateTex(w: procW, h: procH)
        algoOutTex = makePrivateTex(w: procW, h: procH)
        mip.removeAll()
        mipTmp.removeAll()
        histMip.removeAll()
        for i in 0..<6 {
            let s = 1 << i
            // Exact ceil(W/S), ceil(H/S) dimensions!
            let mw = max(1, (procW + s - 1) / s)
            let mh = max(1, (procH + s - 1) / s)
            mip.append(i == 0 ? srcTex : makePrivateTex(w: mw, h: mh))
            mipTmp.append(makePrivateTex(w: mw, h: mh))
            histMip.append(makePrivateTex(w: mw, h: mh))
        }
        resetTemporalHistory()
    }

    private func makeParams(
        coarseW: Int,
        coarseH: Int,
        sigma: Float,
        radius: Int32,
        scale: Int32,
        kawaseOffset: Float,
        sparseMode: Int32,
        isZeroCopy: Int32,
        temporalOn: Int32 = 0,
        taaAlpha: Float = 0.22,
        taaGamma: Float = 1.25
    ) -> MetalParams {
        return MetalParams(
            width: UInt32(procW),
            height: UInt32(procH),
            coarseW: UInt32(coarseW),
            coarseH: UInt32(coarseH),
            sigma: sigma,
            radius: radius,
            scale: scale,
            kawaseOffset: kawaseOffset,
            time: simTime,
            splitX: 0.5,
            compareMode: 0,
            sparseMode: sparseMode,
            isZeroCopy: isZeroCopy,
            displayMode: 0,
            sceneMode: photoTex != nil ? 0 : 1,
            viewportAspect: viewportAspect,
            frameIdx: frameCounter,
            temporalOn: temporalOn,
            taaAlpha: taaAlpha,
            taaGamma: taaGamma,
            cardRect: cardRect,
            dockRect: dockRect
        )
    }

    private func makeBilinearTaps(sigma: Float) -> ([SIMD2<Float>], Int32) {
        if sigma < 0.15 { return ([SIMD2<Float>(1.0, 0.0)], 0) }
        let R = max(1, Int(ceil(sigma * 3.0)))
        var w = [Double](repeating: 0, count: R + 1)
        var sum = 0.0
        for i in 0...R {
            let v = exp(-0.5 * Double(i * i) / Double(sigma * sigma))
            w[i] = v
            sum += (i == 0) ? v : 2.0 * v
        }
        for i in 0...R { w[i] /= sum }
        var taps: [SIMD2<Float>] = [SIMD2<Float>(Float(w[0]), 0.0)]
        var i = 1
        while i <= R {
            if i + 1 <= R {
                let ws = w[i] + w[i + 1]
                let off = (w[i] * Double(i) + w[i + 1] * Double(i + 1)) / ws
                taps.append(SIMD2<Float>(Float(ws), Float(off)))
            } else {
                taps.append(SIMD2<Float>(Float(w[i]), Float(i)))
            }
            i += 2
        }
        return (taps, Int32(taps.count - 1))
    }

    private func floatToHalfBits(_ val: Float) -> UInt16 {
        let bits = val.bitPattern
        let sign = UInt16((bits >> 16) & 0x8000)
        let exp = Int((bits >> 23) & 0xFF) - 127 + 15
        var mant = (bits >> 13) & 0x03FF
        if exp <= 0 {
            if exp < -10 { return sign }
            mant = ((bits & 0x007FFFFF) | 0x00800000) >> UInt32(14 - exp)
            return sign | UInt16(mant)
        } else if exp >= 31 {
            return sign | 0x7C00
        }
        return sign | UInt16(exp << 10) | UInt16(mant)
    }

    private func makeMatrix16x32(sigma: Float) -> [UInt16] {
        let R = 8
        var w = [Double](repeating: 0, count: 2 * R + 1)
        var sum = 0.0
        for i in -R...R {
            w[i + R] = exp(-0.5 * Double(i * i) / Double(sigma * sigma))
            sum += w[i + R]
        }
        for i in 0..<w.count { w[i] /= sum }
        var mat = [UInt16](repeating: 0, count: 16 * 32)
        for r in 0..<16 {
            for k in -R...R {
                let c = r + 8 + k
                if c >= 0 && c < 32 { mat[r * 32 + c] = floatToHalfBits(Float(w[k + R])) }
            }
        }
        return mat
    }

    private func getMps(sigma: Float) -> MPSImageGaussianBlur {
        if cachedMpsBlur == nil || abs(cachedMpsSigma - sigma) > 0.01 {
            let b = MPSImageGaussianBlur(device: device, sigma: sigma)
            b.edgeMode = .clamp
            cachedMpsBlur = b
            cachedMpsSigma = sigma
        }
        return cachedMpsBlur!
    }

    private func scaleLevel(for sigma: Float) -> Int {
        if sigma <= 5.5 { return 0 }
        if sigma <= 10.0 { return 2 }  // 1/4
        if sigma <= 20.0 { return 3 }  // 1/8
        if sigma <= 42.0 { return 4 }  // 1/16
        return 5                       // 1/32
    }

    private func encodeGenerateSource(cb: MTLCommandBuffer, sigma: Float) {
        var pGen = makeParams(coarseW: 1, coarseH: 1, sigma: sigma, radius: 0, scale: 1, kawaseOffset: 1, sparseMode: 0, isZeroCopy: 0)
        let enc = cb.makeComputeCommandEncoder()!
        if let photo = photoTex {
            enc.setComputePipelineState(psoGenPhoto)
            enc.setBytes(&pGen, length: MemoryLayout<MetalParams>.stride, index: 0)
            enc.setTexture(photo, index: 0)
            enc.setTexture(srcTex, index: 1)
        } else {
            enc.setComputePipelineState(psoGenLive)
            enc.setBytes(&pGen, length: MemoryLayout<MetalParams>.stride, index: 0)
            enc.setTexture(srcTex, index: 0)
        }
        enc.dispatchThreads(
            MTLSize(width: procW, height: procH, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
        )
        enc.endEncoding()
    }

    private func encodeAlgorithm(cb: MTLCommandBuffer, algo: String, sigma: Float) -> (coarseTex: MTLTexture, isZeroCopy: Bool, activeScale: Int32) {
        let kLevel = scaleLevel(for: sigma)

        if algo == "mps" {
            getMps(sigma: sigma).encode(commandBuffer: cb, sourceTexture: srcTex, destinationTexture: algoOutTex)
            return (srcTex, false, 1)
        }

        if algo == "copy" {
            let enc = cb.makeComputeCommandEncoder()!
            enc.setComputePipelineState(psoCopy)
            enc.setTexture(srcTex, index: 0)
            enc.setTexture(algoOutTex, index: 1)
            enc.dispatchThreads(
                MTLSize(width: procW, height: procH, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
            )
            enc.endEncoding()
            return (srcTex, false, 1)
        }

        if algo == "kawase" {
            let kawK = sigma <= 4.0 ? 1 : (sigma <= 14.0 ? 3 : (sigma <= 38.0 ? 4 : 5))
            let kawOff: Float = sigma <= 4.0 ? 1.0 : (sigma <= 14.0 ? 1.25 : (sigma <= 38.0 ? 1.75 : 2.15))
            var p = makeParams(coarseW: procW, coarseH: procH, sigma: sigma, radius: 0, scale: 1, kawaseOffset: kawOff, sparseMode: 0, isZeroCopy: 0)
            let enc = cb.makeComputeCommandEncoder()!
            enc.setBytes(&p, length: MemoryLayout<MetalParams>.stride, index: 0)
            enc.setComputePipelineState(psoKawDown)
            for i in 0..<kawK {
                enc.setTexture(mip[i], index: 0)
                enc.setTexture(mip[i + 1], index: 1)
                enc.dispatchThreads(
                    MTLSize(width: mip[i + 1].width, height: mip[i + 1].height, depth: 1),
                    threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
                )
            }
            enc.setComputePipelineState(psoKawUp)
            for i in stride(from: kawK, through: 1, by: -1) {
                let inT = (i == kawK) ? mip[i] : mipTmp[i]
                let outT = (i == 1) ? algoOutTex! : mipTmp[i - 1]
                enc.setTexture(inT, index: 0)
                enc.setTexture(outT, index: 1)
                enc.dispatchThreads(
                    MTLSize(width: outT.width, height: outT.height, depth: 1),
                    threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
                )
            }
            enc.endEncoding()
            return (srcTex, false, 1)
        }

        if algo == "matrix" || (kLevel == 0 && (algo.hasPrefix("hyper") || algo.hasPrefix("bnrc") || algo.hasPrefix("tbnrc"))) {
            let effSigma = min(sigma, 5.5)
            var mat = makeMatrix16x32(sigma: effSigma)
            var p = makeParams(coarseW: procW, coarseH: procH, sigma: effSigma, radius: 8, scale: 1, kawaseOffset: 1, sparseMode: 0, isZeroCopy: 0)
            let enc = cb.makeComputeCommandEncoder()!
            enc.setComputePipelineState(psoMatrixV2)
            enc.setBytes(&mat, length: mat.count * MemoryLayout<UInt16>.stride, index: 0)
            enc.setBytes(&p, length: MemoryLayout<MetalParams>.stride, index: 1)
            enc.setTexture(srcTex, index: 0)
            enc.setTexture(algoOutTex, index: 1)
            enc.dispatchThreadgroups(
                MTLSize(width: (procW + 15) / 16, height: (procH + 15) / 16, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1)
            )
            enc.endEncoding()
            return (srcTex, false, 1)
        }

        let effK = max(2, kLevel)
        let effS = 1 << effK
        let cw = max(1, (procW + effS - 1) / effS)
        let ch = max(1, (procH + effS - 1) / effS)
        let varRem = (Double(sigma) * Double(sigma) - Double(effS * effS - 1) / 12.0 - Double(effS * effS) / 3.0) / Double(effS * effS)
        let resSigma = varRem > 0.01 ? Float(sqrt(varRem)) : 0.0
        var (resTaps, resPairs) = makeBilinearTaps(sigma: resSigma)

        if algo == "smol" {
            let enc = cb.makeComputeCommandEncoder()!
            enc.setComputePipelineState(psoBoxDown)
            for i in 0..<effK {
                enc.setTexture(mip[i], index: 0)
                enc.setTexture(mip[i + 1], index: 1)
                enc.dispatchThreads(
                    MTLSize(width: mip[i + 1].width, height: mip[i + 1].height, depth: 1),
                    threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
                )
            }
            var p = makeParams(coarseW: cw, coarseH: ch, sigma: sigma, radius: resPairs, scale: Int32(effS), kawaseOffset: 1, sparseMode: 0, isZeroCopy: 0)
            enc.setBytes(&p, length: MemoryLayout<MetalParams>.stride, index: 0)
            enc.setBytes(&resTaps, length: resTaps.count * MemoryLayout<SIMD2<Float>>.stride, index: 1)
            enc.setComputePipelineState(psoBilinH)
            enc.setTexture(mip[effK], index: 0)
            enc.setTexture(mipTmp[effK], index: 1)
            enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.setComputePipelineState(psoBilinV)
            enc.setTexture(mipTmp[effK], index: 0)
            enc.setTexture(mip[effK], index: 1)
            enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.setComputePipelineState(psoCubicUp)
            enc.setBytes(&p, length: MemoryLayout<MetalParams>.stride, index: 0)
            enc.setTexture(mip[effK], index: 0)
            enc.setTexture(algoOutTex, index: 1)
            enc.dispatchThreads(MTLSize(width: procW, height: procH, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.endEncoding()
            return (mip[effK], false, Int32(effS))
        }

        let isZC = algo.hasSuffix("_zc")
        let isTemporal = algo.hasPrefix("tbnrc")
        let sparseMode: Int32 = (algo.hasPrefix("bnrc8") || algo.hasPrefix("tbnrc8")) ? 3 : ((algo.hasPrefix("bnrc4") || algo.hasPrefix("tbnrc4")) ? 4 : 0)
        if isTemporal && abs(sigma - lastHistorySigma) > 2.5 {
            resetTemporalHistory()
            lastHistorySigma = sigma
        }
        let useHistBlend: Int32 = (isTemporal && histValid[effK]) ? 1 : 0
        var pDown = makeParams(
            coarseW: cw, coarseH: ch, sigma: sigma, radius: resPairs, scale: Int32(effS),
            kawaseOffset: 1, sparseMode: sparseMode, isZeroCopy: isZC ? 1 : 0,
            temporalOn: isTemporal ? 1 : 0
        )
        var pFused = makeParams(
            coarseW: cw, coarseH: ch, sigma: sigma, radius: resPairs, scale: Int32(effS),
            kawaseOffset: 1, sparseMode: sparseMode, isZeroCopy: isZC ? 1 : 0,
            temporalOn: useHistBlend, taaAlpha: 0.22, taaGamma: 1.25
        )

        let enc = cb.makeComputeCommandEncoder()!
        enc.setBytes(&pDown, length: MemoryLayout<MetalParams>.stride, index: 0)
        enc.setTexture(srcTex, index: 0)
        enc.setTexture(mip[effK], index: 1)

        if effS == 4 {
            enc.setComputePipelineState(psoDir4)
            enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        } else if effS == 8 {
            if sparseMode == 0 {
                enc.setComputePipelineState(psoDir8Simd)
                enc.dispatchThreadgroups(MTLSize(width: (cw + 7) / 8, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
            } else {
                enc.setComputePipelineState(psoDir8BNRC)
                enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
        } else if effS == 16 {
            if sparseMode == 0 {
                enc.setComputePipelineState(psoDir16Simd)
                enc.dispatchThreadgroups(MTLSize(width: (cw + 1) / 2, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
            } else {
                enc.setComputePipelineState(psoDir16BNRC)
                enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
        } else {
            if sparseMode == 0 {
                enc.setComputePipelineState(psoDir32Simd)
                enc.dispatchThreadgroups(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
            } else {
                enc.setComputePipelineState(psoDir32BNRC)
                enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
        }

        enc.setComputePipelineState(psoCoarseFused)
        enc.setBytes(&pFused, length: MemoryLayout<MetalParams>.stride, index: 0)
        enc.setBytes(&resTaps, length: resTaps.count * MemoryLayout<SIMD2<Float>>.stride, index: 1)
        enc.setTexture(mip[effK], index: 0)
        enc.setTexture(mipTmp[effK], index: 1)
        enc.setTexture(histMip[effK], index: 2)
        enc.dispatchThreadgroups(
            MTLSize(width: (cw + 15) / 16, height: (ch + 15) / 16, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
        )

        let finalCoarse: MTLTexture
        if isTemporal {
            swap(&mipTmp[effK], &histMip[effK])
            histValid[effK] = true
            finalCoarse = histMip[effK]
        } else {
            finalCoarse = mipTmp[effK]
        }

        if !isZC {
            enc.setComputePipelineState(psoCubicUp)
            enc.setBytes(&pFused, length: MemoryLayout<MetalParams>.stride, index: 0)
            enc.setTexture(finalCoarse, index: 0)
            enc.setTexture(algoOutTex, index: 1)
            enc.dispatchThreads(MTLSize(width: procW, height: procH, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        }
        enc.endEncoding()
        return (finalCoarse, isZC, Int32(effS))
    }

    // =========================================================================
    // Rigorous Hardware-Timed GPU Benchmark Suite (10 warmup + 40 median runs)
    // =========================================================================
    private func runSingleResolutionSuite(label: String, width: Int, height: Int, sigma: Float) -> ResolutionBenchmarkResult {
        allocateProcessingTextures(w: width, h: height)
        viewportAspect = Float(width) / Float(height)

        // Populate srcTex with real tokyo_neon.jpg pixels so GPU bandwidth & compression reflect real photography
        if let cbInit = queue.makeCommandBuffer() {
            encodeGenerateSource(cb: cbInit, sigma: sigma)
            cbInit.commit()
            cbInit.waitUntilCompleted()
        }

        let specs: [(key: String, displayName: String, shortName: String, sigma: Float)] = [
            ("copy",           "Raw Copy",                             "Raw Copy",           sigma),
            ("mps",            "Apple MPSImageGaussianBlur",           "MPS Gaussian",       sigma),
            ("kawase",         "Dual Kawase",                          "Dual Kawase",        sigma),
            ("smol",           "Smol Gaussian",                        "Smol Gaussian",      sigma),
            ("hyper_exact_zc", "HyperBlur-Exact (ZeroCopy)",           "HyperBlur-Exact ZC", sigma),
            ("bnrc4_zc",       "HyperBlur BN-RC4 (Static ZC)",         "HB BN-RC4 (Static)", sigma),
            ("tbnrc4_zc",      "HyperBlur T-BN-RC4 (Temporal ZC)",     "HB T-BN-RC4 (Temp)", sigma),
            ("tbnrc8_zc",      "HyperBlur T-BN-RC8 (Temporal ZC)",     "HB T-BN-RC8 (Temp)", sigma),
            ("matrix",         "HyperBlur-Matrix (simd8x8 @ sigma=3)", "HB-Matrix (σ=3)",    3.0),
        ]

        let warmupRuns = 10
        let timedRuns = 40
        var rawMedians: [(spec: (key: String, displayName: String, shortName: String, sigma: Float), medianMs: Double)] = []
        var mpsBaselineMs: Double = 1.0

        NSLog("HYPERBLUR_IOS_BENCH: ================================================================")
        NSLog("HYPERBLUR_IOS_BENCH: Suite %@ (%dx%d, sigma=%.1f) on %@", label, width, height, sigma, device.name)
        NSLog("HYPERBLUR_IOS_BENCH: Warmup=%d, Timed=%d (Hardware cb.gpuEndTime - cb.gpuStartTime)", warmupRuns, timedRuns)

        for spec in specs {
            resetTemporalHistory()
            for _ in 0..<warmupRuns {
                autoreleasepool {
                    frameCounter &+= 1
                    let cb = queue.makeCommandBuffer()!
                    _ = encodeAlgorithm(cb: cb, algo: spec.key, sigma: spec.sigma)
                    cb.commit()
                    cb.waitUntilCompleted()
                }
            }

            var timesMs: [Double] = []
            timesMs.reserveCapacity(timedRuns)
            for _ in 0..<timedRuns {
                autoreleasepool {
                    frameCounter &+= 1
                    let cb = queue.makeCommandBuffer()!
                    _ = encodeAlgorithm(cb: cb, algo: spec.key, sigma: spec.sigma)
                    cb.commit()
                    cb.waitUntilCompleted()
                    let gpuMs = max(0.0, (cb.gpuEndTime - cb.gpuStartTime) * 1000.0)
                    timesMs.append(gpuMs)
                }
            }
            timesMs.sort()
            let med = timesMs[timesMs.count / 2]
            if spec.key == "mps" {
                mpsBaselineMs = max(0.0001, med)
            }
            rawMedians.append((spec, med))
        }

        var entries: [BenchmarkEntry] = []
        for item in rawMedians {
            let sp: Double? = (item.spec.key == "matrix") ? nil : (mpsBaselineMs / max(0.0001, item.medianMs))
            let entry = BenchmarkEntry(
                key: item.spec.key,
                displayName: item.spec.displayName,
                shortName: item.spec.shortName,
                sigmaUsed: item.spec.sigma,
                medianMs: item.medianMs,
                speedupVsMPS: sp
            )
            entries.append(entry)
            if let speedup = sp {
                NSLog("HYPERBLUR_IOS_BENCH: [%@] %-38s | %7.4f ms | %6.2fx vs MPS",
                      label, (item.spec.displayName as NSString).utf8String!, item.medianMs, speedup)
            } else {
                NSLog("HYPERBLUR_IOS_BENCH: [%@] %-38s | %7.4f ms | (sigma=3.0)",
                      label, (item.spec.displayName as NSString).utf8String!, item.medianMs)
            }
        }

        return ResolutionBenchmarkResult(label: label, width: width, height: height, sigma: sigma, entries: entries)
    }

    func runFullBenchmarkSuite() -> FullBenchmarkReport {
        let model = UIDevice.current.model
        let osVer = UIDevice.current.systemVersion
        NSLog("HYPERBLUR_IOS_BENCH: Starting HyperBlur iOS Metal Benchmark Suite on %@ (iOS %@, %@)", device.name, osVer, model)

        let suite4K = runSingleResolutionSuite(label: "4K", width: 3840, height: 2160, sigma: 64.0)
        let suite1080p = runSingleResolutionSuite(label: "1080p", width: 1920, height: 1080, sigma: 32.0)

        let report = FullBenchmarkReport(
            gpuName: device.name,
            deviceModel: model,
            systemVersion: osVer,
            suite4K: suite4K,
            suite1080p: suite1080p
        )
        NSLog("HYPERBLUR_IOS_BENCH: ================================================================")
        NSLog("HYPERBLUR_IOS_BENCH: COMPLETE\n%@", report.formattedCompactTable())
        return report
    }

    // =========================================================================
    // Live 60/120Hz Liquid Glass Frosted Card Showcase (T-BN-RC4 Zero-Copy)
    // =========================================================================
    func configureForLiveShowcase(drawableWidth: Int, drawableHeight: Int) {
        let w = max(320, drawableWidth)
        let h = max(320, drawableHeight)
        if procW != w || procH != h {
            allocateProcessingTextures(w: w, h: h)
        }
        viewportAspect = Float(w) / Float(h)
        // Use a lush sigma proportional to portrait Retina height (~44px @ ~2600px height -> 1/32 coarse)
        liveSigma = max(32.0, min(64.0, Float(max(w, h)) * 0.018))
        resetTemporalHistory()
    }

    func drawLiveFrame(in view: MTKView, dt: Float) {
        guard let drawable = view.currentDrawable else { return }
        let dw = drawable.texture.width
        let dh = drawable.texture.height
        if procW != dw || procH != dh {
            configureForLiveShowcase(drawableWidth: dw, drawableHeight: dh)
        }

        simTime += dt
        frameCounter &+= 1
        viewportAspect = Float(dw) / Float(max(1, dh))

        // Silky smooth Lissajous / figure-8 gliding Liquid Glass card in the open central showcase zone
        let cx: Float = 0.50 + 0.17 * sin(simTime * 0.85)
        let cy: Float = 0.37 + 0.11 * sin(simTime * 1.25) * cos(simTime * 0.45)
        let halfW: Float = 0.29
        let halfH: Float = 0.125
        cardRect = SIMD4<Float>(cx - halfW, cy - halfH, cx + halfW, cy + halfH)
        dockRect = SIMD4<Float>(0.0, 0.0, 0.0, 0.0)

        guard let cb = queue.makeCommandBuffer() else { return }

        // 1. Render subtle Ken Burns tokyo_neon.jpg into native-resolution srcTex
        encodeGenerateSource(cb: cb, sigma: liveSigma)

        // 2. Run T-BN-RC4 Zero-Copy (only produces tiny ~38x82 coarse texture!)
        let (coarseTex, isZC, activeScale) = encodeAlgorithm(cb: cb, algo: "tbnrc4_zc", sigma: liveSigma)

        // 3. Composite silky Liquid Glass frosted card via 4-tap Cubic B-Spline directly to drawable
        var pComp = makeParams(
            coarseW: coarseTex.width,
            coarseH: coarseTex.height,
            sigma: liveSigma,
            radius: 0,
            scale: activeScale,
            kawaseOffset: 1,
            sparseMode: 4,
            isZeroCopy: isZC ? 1 : 0
        )
        let enc = cb.makeComputeCommandEncoder()!
        enc.setComputePipelineState(psoCompose)
        enc.setBytes(&pComp, length: MemoryLayout<MetalParams>.stride, index: 0)
        enc.setTexture(srcTex, index: 0)
        enc.setTexture(algoOutTex, index: 1)
        enc.setTexture(coarseTex, index: 2)
        enc.setTexture(drawable.texture, index: 3)
        enc.dispatchThreads(
            MTLSize(width: dw, height: dh, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
        )
        enc.endEncoding()

        cb.present(drawable)
        cb.addCompletedHandler { [weak self] completed in
            guard let self = self else { return }
            let ms = max(0.001, (completed.gpuEndTime - completed.gpuStartTime) * 1000.0)
            self.lastLiveTotalMs = ms
        }
        cb.commit()
    }
}
