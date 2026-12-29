package com.hyperblur.bench

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.opengl.GLES30
import android.opengl.GLES31
import android.opengl.GLSurfaceView
import android.os.Build
import android.util.Log
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

data class AlgoResult(
    val name: String,
    val medianMs: Double,
    val minMs: Double,
    val p95Ms: Double
)

data class SuiteResult(
    val label: String,
    val width: Int,
    val height: Int,
    val sigma: Float,
    val scale: Int,
    val coarseW: Int,
    val coarseH: Int,
    val kawaseLevels: Int,
    val results: List<AlgoResult>
) {
    fun byName(name: String): Double = results.firstOrNull { it.name == name }?.medianMs ?: 0.0
}

class HyperBlurRenderer(
    private val context: Context,
    private val onHudUpdate: (String) -> Unit
) : GLSurfaceView.Renderer {

    companion object {
        private const val TAG = HyperBlurShaders.TAG
        private const val WARMUP_ITERS = 8
        private const val TIMED_ITERS = 30
        private const val TAA_ALPHA = 0.22f
        private const val TAA_GAMMA = 1.25f
        private const val BARRIER_ALL =
            GLES31.GL_SHADER_IMAGE_ACCESS_BARRIER_BIT or GLES31.GL_TEXTURE_FETCH_BARRIER_BIT
    }

    private var viewportW = 1920
    private var viewportH = 1080

    private var gpuRenderer = "Unknown GPU"
    private var gpuVendor = "Unknown Vendor"
    private var glVersion = "Unknown GL"

    // Shader programs
    private var progBlit = 0
    private var progCopy = 0
    private var progGaussH = 0
    private var progGaussV = 0
    private var progKawaseDown = 0
    private var progKawaseUp = 0
    private var progBoxDown = 0
    private var progCubicUp = 0
    private var progDirect32 = 0
    private var progDirect16 = 0
    private var progBnrc4 = 0
    private var progFusedTaa = 0
    private var progLiquidGlass = 0
    private var emptyVao = 0

    // Source photo texture
    private var photoTex = 0
    private var photoW = 0
    private var photoH = 0

    // Live Liquid Glass demo resources (1080p animated source -> 120x67 T-BN-RC4 coarse)
    private var liveReady = false
    private val liveW = 1920
    private val liveH = 1080
    private val liveScale = 16
    private val liveCoarseW = liveW / liveScale // 120
    private val liveCoarseH = liveH / liveScale // 67
    private var liveSrcTex = 0
    private var liveCoarseRawTex = 0
    private var liveHistTexA = 0
    private var liveHistTexB = 0
    private var liveResTapSsbo = 0
    private var liveResPairs = 0

    private var liveFrameIdx = 0
    private var demoStartNs = 0L
    private var lastHudRefreshNs = 0L
    private var fpsFrameCount = 0
    private var liveFps = 0.0
    private var liveComputeMsEma = 0.0

    private var suite1080p: SuiteResult? = null
    private var suite4k: SuiteResult? = null
    private var initFailedReason: String? = null

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        gpuRenderer = GLES31.glGetString(GLES31.GL_RENDERER) ?: "Unknown"
        gpuVendor = GLES31.glGetString(GLES31.GL_VENDOR) ?: "Unknown"
        glVersion = GLES31.glGetString(GLES31.GL_VERSION) ?: "Unknown"

        val major = IntArray(1)
        val minor = IntArray(1)
        GLES31.glGetIntegerv(GLES30.GL_MAJOR_VERSION, major, 0)
        GLES31.glGetIntegerv(GLES30.GL_MINOR_VERSION, minor, 0)

        Log.i(TAG, "================================================================================")
        Log.i(TAG, "HYPERBLUR ANDROID OPENGL ES 3.1 COMPUTE BENCHMARK")
        Log.i(TAG, "Device  : ${Build.MANUFACTURER} ${Build.MODEL} (Android API ${Build.VERSION.SDK_INT})")
        Log.i(TAG, "Vendor  : $gpuVendor")
        Log.i(TAG, "Renderer: $gpuRenderer")
        Log.i(TAG, "GL Ver  : $glVersion (parsed ${major[0]}.${minor[0]})")
        Log.i(TAG, "================================================================================")

        if (major[0] < 3 || (major[0] == 3 && minor[0] < 1)) {
            initFailedReason = "OpenGL ES 3.1+ required (found ${major[0]}.${minor[0]})"
            Log.e(TAG, initFailedReason!!)
            onHudUpdate("ERROR: $initFailedReason\nGPU: $gpuRenderer")
            return
        }

        onHudUpdate(
            "HYPERBLUR — ANDROID GLES 3.1 COMPUTE\n" +
                "GPU: $gpuRenderer ($gpuVendor)\n" +
                "Compiling ES 3.1 compute shaders & running 1080p + 4K benchmark..."
        )

        if (!compileAllPrograms()) {
            initFailedReason = "Shader compilation failed (see logcat $TAG)"
            onHudUpdate("ERROR: $initFailedReason\nGPU: $gpuRenderer")
            return
        }

        val vaoArr = IntArray(1)
        GLES30.glGenVertexArrays(1, vaoArr, 0)
        emptyVao = vaoArr[0]

        if (!loadPhotoAsset("tokyo_neon.jpg")) {
            initFailedReason = "Failed to load assets/tokyo_neon.jpg"
            Log.e(TAG, initFailedReason!!)
            onHudUpdate("ERROR: $initFailedReason")
            return
        }

        try {
            suite1080p = runBenchmarkSuite(
                label = "1080p",
                width = 1920,
                height = 1080,
                sigma = 32f,
                scaleLevel = 4, // S = 16 -> 120x67 coarse
                kawaseLevels = 4,
                kawaseOffset = 1.75f
            )
            onHudUpdate(formatHud(liveFps = 0.0, liveMs = 0.0, statusNote = "Running 4K UHD (sigma=64)..."))

            suite4k = runBenchmarkSuite(
                label = "4K_UHD",
                width = 3840,
                height = 2160,
                sigma = 64f,
                scaleLevel = 5, // S = 32 -> 120x67 coarse
                kawaseLevels = 5,
                kawaseOffset = 2.15f
            )

            logFinalSummary()
            setupLiveLiquidGlassPipeline()
            demoStartNs = System.nanoTime()
            lastHudRefreshNs = demoStartNs
            onHudUpdate(formatHud(liveFps = 0.0, liveMs = 0.0, statusNote = null))
        } catch (t: Throwable) {
            initFailedReason = "Benchmark exception: ${t.message}"
            Log.e(TAG, "Benchmark failed cleanly", t)
            onHudUpdate("ERROR: ${t.message}\nGPU: $gpuRenderer")
        }
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) {
        viewportW = max(1, width)
        viewportH = max(1, height)
        GLES31.glViewport(0, 0, viewportW, viewportH)
    }

    override fun onDrawFrame(gl: GL10?) {
        GLES31.glViewport(0, 0, viewportW, viewportH)
        GLES31.glClearColor(0.03f, 0.04f, 0.07f, 1.0f)
        GLES31.glClear(GLES31.GL_COLOR_BUFFER_BIT)

        if (!liveReady || initFailedReason != null) return

        val nowNs = System.nanoTime()
        val elapsedSec = (nowNs - demoStartNs) / 1_000_000_000.0f

        // Smooth subtle Ken Burns pan of tokyo_neon.jpg into live 1080p source texture
        val panX = 0.025f * sin(elapsedSec * 0.45f)
        val panY = 0.018f * cos(elapsedSec * 0.37f)
        dispatchBlitResize(photoTex, liveSrcTex, liveW, liveH, panX, panY, 1.08f)

        // Ping-pong temporal history textures for live HyperBlur T-BN-RC4 compute pipeline
        val histIn = if ((liveFrameIdx and 1) == 0) liveHistTexA else liveHistTexB
        val histOut = if ((liveFrameIdx and 1) == 0) liveHistTexB else liveHistTexA

        val tCompute0 = System.nanoTime()
        dispatchBnrc4Down(
            srcTex = liveSrcTex,
            dstTex = liveCoarseRawTex,
            srcW = liveW,
            srcH = liveH,
            coarseW = liveCoarseW,
            coarseH = liveCoarseH,
            scale = liveScale,
            temporalOn = 1,
            frameIdx = liveFrameIdx
        )
        dispatchFusedResidualTaa(
            inTex = liveCoarseRawTex,
            histTex = histIn,
            outTex = histOut,
            coarseW = liveCoarseW,
            coarseH = liveCoarseH,
            tapSsbo = liveResTapSsbo,
            numPairs = liveResPairs,
            temporalOn = 1,
            frameIdx = liveFrameIdx
        )
        val tCompute1 = System.nanoTime()
        val curComputeMs = (tCompute1 - tCompute0) / 1_000_000.0
        liveComputeMsEma = if (liveFrameIdx == 0) curComputeMs else liveComputeMsEma * 0.92 + curComputeMs * 0.08

        // Render full-screen Liquid Glass frosted card with 4-tap Cubic B-Spline refraction
        GLES31.glUseProgram(progLiquidGlass)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, liveSrcTex)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE1)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, histOut)

        GLES31.glUniform2f(GLES31.glGetUniformLocation(progLiquidGlass, "uViewportSize"), viewportW.toFloat(), viewportH.toFloat())
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progLiquidGlass, "uBgSize"), liveW.toFloat(), liveH.toFloat())
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progLiquidGlass, "uCoarseSize"), liveCoarseW.toFloat(), liveCoarseH.toFloat())
        GLES31.glUniform1f(GLES31.glGetUniformLocation(progLiquidGlass, "uTime"), elapsedSec)

        GLES30.glBindVertexArray(emptyVao)
        GLES31.glDrawArrays(GLES31.GL_TRIANGLES, 0, 3)
        GLES30.glBindVertexArray(0)

        liveFrameIdx++
        fpsFrameCount++

        val hudDeltaNs = nowNs - lastHudRefreshNs
        if (hudDeltaNs >= 500_000_000L) {
            liveFps = fpsFrameCount * 1_000_000_000.0 / hudDeltaNs.toDouble()
            fpsFrameCount = 0
            lastHudRefreshNs = nowNs
            onHudUpdate(formatHud(liveFps = liveFps, liveMs = liveComputeMsEma, statusNote = null))
        }
    }

    // =========================================================================
    // Compilation & Resource Setup
    // =========================================================================
    private fun compileAllPrograms(): Boolean {
        progBlit = HyperBlurShaders.compileComputeProgram("BLIT_RESIZE", HyperBlurShaders.BLIT_RESIZE_CS)
        progCopy = HyperBlurShaders.compileComputeProgram("RAW_COPY", HyperBlurShaders.RAW_COPY_CS)
        progGaussH = HyperBlurShaders.compileComputeProgram("BILIN_GAUSS_H", HyperBlurShaders.BILINEAR_GAUSSIAN_H_CS)
        progGaussV = HyperBlurShaders.compileComputeProgram("BILIN_GAUSS_V", HyperBlurShaders.BILINEAR_GAUSSIAN_V_CS)
        progKawaseDown = HyperBlurShaders.compileComputeProgram("KAWASE_DOWN", HyperBlurShaders.KAWASE_DOWN_CS)
        progKawaseUp = HyperBlurShaders.compileComputeProgram("KAWASE_UP", HyperBlurShaders.KAWASE_UP_CS)
        progBoxDown = HyperBlurShaders.compileComputeProgram("BOX_DOWN_2X", HyperBlurShaders.BOX_DOWN_2X_CS)
        progCubicUp = HyperBlurShaders.compileComputeProgram("CUBIC_BSPLINE_UP", HyperBlurShaders.CUBIC_BSPLINE_UPSAMPLE_CS)
        progDirect32 = HyperBlurShaders.compileComputeProgram("DIRECT_DOWN_32X", HyperBlurShaders.HYPERBLUR_DIRECT_DOWN_32X_CS)
        progDirect16 = HyperBlurShaders.compileComputeProgram("DIRECT_DOWN_16X", HyperBlurShaders.HYPERBLUR_DIRECT_DOWN_16X_CS)
        progBnrc4 = HyperBlurShaders.compileComputeProgram("BNRC4_DOWN", HyperBlurShaders.HYPERBLUR_BNRC4_DOWN_CS)
        progFusedTaa = HyperBlurShaders.compileComputeProgram("FUSED_RESIDUAL_TAA", HyperBlurShaders.COARSE_FUSED_RESIDUAL_TAA_CS)
        progLiquidGlass = HyperBlurShaders.compileGraphicsProgram(
            "LIQUID_GLASS",
            HyperBlurShaders.LIQUID_GLASS_VS,
            HyperBlurShaders.LIQUID_GLASS_FS
        )

        val all = intArrayOf(
            progBlit, progCopy, progGaussH, progGaussV,
            progKawaseDown, progKawaseUp, progBoxDown, progCubicUp,
            progDirect32, progDirect16, progBnrc4, progFusedTaa, progLiquidGlass
        )
        val ok = all.all { it != 0 }
        Log.i(TAG, "Shader compilation status: ${if (ok) "ALL 13 PROGRAMS OK" else "FAILED"}")
        return ok
    }

    private fun loadPhotoAsset(assetName: String): Boolean {
        val opts = BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
            inScaled = false
            inPremultiplied = false
        }
        val bmp = context.assets.open(assetName).use { BitmapFactory.decodeStream(it, null, opts) }
            ?: return false

        photoW = bmp.width
        photoH = bmp.height
        val rgbaBmp = if (bmp.config == Bitmap.Config.ARGB_8888) bmp else bmp.copy(Bitmap.Config.ARGB_8888, false)
        val buf = ByteBuffer.allocateDirect(photoW * photoH * 4).order(ByteOrder.nativeOrder())
        rgbaBmp.copyPixelsToBuffer(buf)
        buf.position(0)

        photoTex = createImmutableTexture(photoW, photoH)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, photoTex)
        GLES31.glTexSubImage2D(
            GLES31.GL_TEXTURE_2D, 0, 0, 0, photoW, photoH,
            GLES31.GL_RGBA, GLES31.GL_UNSIGNED_BYTE, buf
        )
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, 0)

        if (rgbaBmp !== bmp) rgbaBmp.recycle()
        bmp.recycle()
        Log.i(TAG, "Loaded $assetName into immutable GL_RGBA8 texture (${photoW}x${photoH})")
        return true
    }

    private fun setupLiveLiquidGlassPipeline() {
        liveSrcTex = createImmutableTexture(liveW, liveH)
        liveCoarseRawTex = createImmutableTexture(liveCoarseW, liveCoarseH)
        liveHistTexA = createImmutableTexture(liveCoarseW, liveCoarseH)
        liveHistTexB = createImmutableTexture(liveCoarseW, liveCoarseH)

        val resSigma = computeResidualSigma(sigma = 32f, scale = liveScale)
        val (taps, pairs) = buildBilinearGaussianTaps(resSigma)
        liveResPairs = pairs
        liveResTapSsbo = createTapSsbo(taps)

        // Seed initial frame so frame 0 history is warm (distinct readonly/writeonly image bindings)
        dispatchBlitResize(photoTex, liveSrcTex, liveW, liveH, 0f, 0f, 1.08f)
        dispatchBnrc4Down(liveSrcTex, liveCoarseRawTex, liveW, liveH, liveCoarseW, liveCoarseH, liveScale, 1, 0)
        dispatchFusedResidualTaa(liveCoarseRawTex, liveHistTexB, liveHistTexA, liveCoarseW, liveCoarseH, liveResTapSsbo, liveResPairs, 0, 0)
        GLES31.glFinish()
        liveReady = true
    }

    // =========================================================================
    // Benchmark Suite Execution (1080p sigma=32 & 4K sigma=64)
    // =========================================================================
    private fun runBenchmarkSuite(
        label: String,
        width: Int,
        height: Int,
        sigma: Float,
        scaleLevel: Int,
        kawaseLevels: Int,
        kawaseOffset: Float
    ): SuiteResult {
        val scale = 1 shl scaleLevel
        val coarseW = max(1, width shr scaleLevel)
        val coarseH = max(1, height shr scaleLevel)
        val maxMipLevel = max(scaleLevel, kawaseLevels)

        val texturesToDelete = ArrayList<Int>()
        val buffersToDelete = ArrayList<Int>()

        fun makeTex(w: Int, h: Int): Int {
            val t = createImmutableTexture(max(1, w), max(1, h))
            texturesToDelete.add(t)
            return t
        }

        val srcTex = makeTex(width, height)
        val dstTex = makeTex(width, height)
        val tmpFullTex = makeTex(width, height)

        val mipW = IntArray(maxMipLevel + 1) { lvl -> max(1, width shr lvl) }
        val mipH = IntArray(maxMipLevel + 1) { lvl -> max(1, height shr lvl) }
        val mipTex = IntArray(maxMipLevel + 1) { lvl -> if (lvl == 0) srcTex else makeTex(mipW[lvl], mipH[lvl]) }
        val mipTmpTex = IntArray(maxMipLevel + 1) { lvl -> if (lvl == 0) tmpFullTex else makeTex(mipW[lvl], mipH[lvl]) }

        val histTexA = makeTex(coarseW, coarseH)
        val histTexB = makeTex(coarseW, coarseH)

        // Blit tokyo_neon.jpg into full-resolution source texture
        dispatchBlitResize(photoTex, srcTex, width, height, 0f, 0f, 1.0f)
        GLES31.glFinish()

        // Full-resolution Separable Bilinear Gaussian taps
        val (fullTaps, fullPairs) = buildBilinearGaussianTaps(sigma)
        val fullTapSsbo = createTapSsbo(fullTaps).also { buffersToDelete.add(it) }

        // Residual Gaussian taps on coarse grid (variance-matched)
        val resSigma = computeResidualSigma(sigma, scale)
        val (resTaps, resPairs) = buildBilinearGaussianTaps(resSigma)
        val resTapSsbo = createTapSsbo(resTaps).also { buffersToDelete.add(it) }

        // Seed history buffer once so T-BN-RC4 reads valid content (distinct readonly/writeonly image bindings)
        dispatchBnrc4Down(srcTex, mipTex[scaleLevel], width, height, coarseW, coarseH, scale, 1, 0)
        dispatchFusedResidualTaa(mipTex[scaleLevel], histTexB, histTexA, coarseW, coarseH, resTapSsbo, resPairs, 0, 0)
        GLES31.glFinish()

        val results = ArrayList<AlgoResult>()

        // (a) Raw Copy (Memory Bandwidth Ceiling)
        results.add(measureAlgo("Raw Copy") {
            dispatchRawCopy(srcTex, dstTex, width, height)
        })

        // (b) Separable Bilinear Gaussian (full-resolution H + V)
        results.add(measureAlgo("Separable Bilinear Gaussian") {
            dispatchBilinearGaussianH(srcTex, tmpFullTex, width, height, fullTapSsbo, fullPairs)
            dispatchBilinearGaussianV(tmpFullTex, dstTex, width, height, fullTapSsbo, fullPairs)
        })

        // (c) Dual Kawase (down/up pyramid)
        results.add(measureAlgo("Dual Kawase") {
            for (i in 0 until kawaseLevels) {
                dispatchKawaseDown(
                    inTex = mipTex[i],
                    outTex = mipTex[i + 1],
                    inW = mipW[i],
                    inH = mipH[i],
                    outW = mipW[i + 1],
                    outH = mipH[i + 1],
                    offset = kawaseOffset
                )
            }
            for (i in kawaseLevels downTo 1) {
                val inT = if (i == kawaseLevels) mipTex[i] else mipTmpTex[i]
                val outT = if (i == 1) dstTex else mipTmpTex[i - 1]
                dispatchKawaseUp(
                    inTex = inT,
                    outTex = outT,
                    inW = mipW[i],
                    inH = mipH[i],
                    outW = mipW[i - 1],
                    outH = mipH[i - 1],
                    offset = kawaseOffset
                )
            }
        })

        // (d) Smol Gaussian (2x-box chain + H/V residual + 4-tap Cubic B-Spline)
        results.add(measureAlgo("Smol Gaussian") {
            for (i in 0 until scaleLevel) {
                dispatchBoxDown2x(
                    inTex = mipTex[i],
                    outTex = mipTex[i + 1],
                    inW = mipW[i],
                    inH = mipH[i],
                    outW = mipW[i + 1],
                    outH = mipH[i + 1]
                )
            }
            dispatchBilinearGaussianH(mipTex[scaleLevel], mipTmpTex[scaleLevel], coarseW, coarseH, resTapSsbo, resPairs)
            dispatchBilinearGaussianV(mipTmpTex[scaleLevel], mipTex[scaleLevel], coarseW, coarseH, resTapSsbo, resPairs)
            dispatchCubicBSplineUp(mipTex[scaleLevel], dstTex, coarseW, coarseH, width, height)
        })

        // (e) HyperBlur-Exact (ZeroCopy): Direct 16x/32x tile reduction + fused shared-memory 2D residual
        results.add(measureAlgo("HyperBlur-Exact (ZeroCopy)") {
            if (scale == 32) {
                dispatchDirectDown32x(srcTex, mipTex[scaleLevel], width, height, coarseW, coarseH)
            } else {
                dispatchDirectDown16x(srcTex, mipTex[scaleLevel], width, height, coarseW, coarseH)
            }
            dispatchFusedResidualTaa(
                inTex = mipTex[scaleLevel],
                histTex = histTexA,
                outTex = mipTmpTex[scaleLevel],
                coarseW = coarseW,
                coarseH = coarseH,
                tapSsbo = resTapSsbo,
                numPairs = resPairs,
                temporalOn = 0,
                frameIdx = 1
            )
        })

        // (f) HyperBlur BN-RC4 (Static ZeroCopy): 4-tap Blue-Noise Rotated Centrosymmetric + fused 2D residual
        results.add(measureAlgo("HyperBlur BN-RC4 (Static ZeroCopy)") {
            dispatchBnrc4Down(srcTex, mipTex[scaleLevel], width, height, coarseW, coarseH, scale, 0, 0)
            dispatchFusedResidualTaa(
                inTex = mipTex[scaleLevel],
                histTex = histTexA,
                outTex = mipTmpTex[scaleLevel],
                coarseW = coarseW,
                coarseH = coarseH,
                tapSsbo = resTapSsbo,
                numPairs = resPairs,
                temporalOn = 0,
                frameIdx = 1
            )
        })

        // (g) HyperBlur T-BN-RC4 (Temporal ZeroCopy): Golden-ratio BN-RC4 + fused 3x3 variance-clamped EMA
        results.add(measureAlgo("HyperBlur T-BN-RC4 (Temporal ZeroCopy)") { iter ->
            val hIn = if ((iter and 1) == 0) histTexA else histTexB
            val hOut = if ((iter and 1) == 0) histTexB else histTexA
            dispatchBnrc4Down(srcTex, mipTex[scaleLevel], width, height, coarseW, coarseH, scale, 1, iter + 1)
            dispatchFusedResidualTaa(
                inTex = mipTex[scaleLevel],
                histTex = hIn,
                outTex = hOut,
                coarseW = coarseW,
                coarseH = coarseH,
                tapSsbo = resTapSsbo,
                numPairs = resPairs,
                temporalOn = 1,
                frameIdx = iter + 1
            )
        })

        // Check GL error state cleanly
        val glErr = GLES31.glGetError()
        if (glErr != GLES31.GL_NO_ERROR) {
            Log.w(TAG, "GL error detected during $label suite: 0x${Integer.toHexString(glErr)}")
        }

        // Release benchmark textures & SSBOs before next resolution / live demo
        if (texturesToDelete.isNotEmpty()) {
            val arr = texturesToDelete.toIntArray()
            GLES31.glDeleteTextures(arr.size, arr, 0)
        }
        if (buffersToDelete.isNotEmpty()) {
            val arr = buffersToDelete.toIntArray()
            GLES31.glDeleteBuffers(arr.size, arr, 0)
        }

        val suite = SuiteResult(
            label = label,
            width = width,
            height = height,
            sigma = sigma,
            scale = scale,
            coarseW = coarseW,
            coarseH = coarseH,
            kawaseLevels = kawaseLevels,
            results = results
        )
        logSuite(suite)
        return suite
    }

    private fun measureAlgo(name: String, block: (Int) -> Unit): AlgoResult {
        for (i in 0 until WARMUP_ITERS) {
            block(i)
        }
        GLES31.glFinish()

        val times = DoubleArray(TIMED_ITERS)
        for (i in 0 until TIMED_ITERS) {
            val t0 = System.nanoTime()
            block(WARMUP_ITERS + i)
            GLES31.glFinish()
            val t1 = System.nanoTime()
            times[i] = (t1 - t0) / 1_000_000.0
        }
        times.sort()
        val median = times[TIMED_ITERS / 2]
        val minVal = times[0]
        val p95 = times[((TIMED_ITERS - 1) * 0.95).toInt()]
        return AlgoResult(name, median, minVal, p95)
    }

    // =========================================================================
    // Compute Dispatch Helpers
    // =========================================================================
    private fun dispatchBlitResize(
        srcTex: Int, dstTex: Int, outW: Int, outH: Int,
        panX: Float, panY: Float, zoom: Float
    ) {
        GLES31.glUseProgram(progBlit)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, srcTex)
        GLES31.glBindImageTexture(0, dstTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progBlit, "uOutSize"), outW, outH)
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progBlit, "uPanOffset"), panX, panY)
        GLES31.glUniform1f(GLES31.glGetUniformLocation(progBlit, "uZoom"), zoom)
        GLES31.glDispatchCompute((outW + 15) / 16, (outH + 15) / 16, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchRawCopy(srcTex: Int, dstTex: Int, w: Int, h: Int) {
        GLES31.glUseProgram(progCopy)
        GLES31.glBindImageTexture(0, srcTex, 0, false, 0, GLES31.GL_READ_ONLY, GLES30.GL_RGBA8)
        GLES31.glBindImageTexture(1, dstTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progCopy, "uSize"), w, h)
        GLES31.glDispatchCompute((w + 15) / 16, (h + 15) / 16, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchBilinearGaussianH(
        inTex: Int, outTex: Int, w: Int, h: Int, tapSsbo: Int, numPairs: Int
    ) {
        GLES31.glUseProgram(progGaussH)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, inTex)
        GLES31.glBindImageTexture(0, outTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glBindBufferBase(GLES31.GL_SHADER_STORAGE_BUFFER, 0, tapSsbo)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progGaussH, "uSize"), w, h)
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progGaussH, "uInvSize"), 1f / w, 1f / h)
        GLES31.glUniform1i(GLES31.glGetUniformLocation(progGaussH, "uNumPairs"), numPairs)
        GLES31.glDispatchCompute((w + 15) / 16, (h + 15) / 16, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchBilinearGaussianV(
        inTex: Int, outTex: Int, w: Int, h: Int, tapSsbo: Int, numPairs: Int
    ) {
        GLES31.glUseProgram(progGaussV)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, inTex)
        GLES31.glBindImageTexture(0, outTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glBindBufferBase(GLES31.GL_SHADER_STORAGE_BUFFER, 0, tapSsbo)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progGaussV, "uSize"), w, h)
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progGaussV, "uInvSize"), 1f / w, 1f / h)
        GLES31.glUniform1i(GLES31.glGetUniformLocation(progGaussV, "uNumPairs"), numPairs)
        GLES31.glDispatchCompute((w + 15) / 16, (h + 15) / 16, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchKawaseDown(
        inTex: Int, outTex: Int, inW: Int, inH: Int, outW: Int, outH: Int, offset: Float
    ) {
        GLES31.glUseProgram(progKawaseDown)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, inTex)
        GLES31.glBindImageTexture(0, outTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progKawaseDown, "uOutSize"), outW, outH)
        GLES31.glUniform2f(
            GLES31.glGetUniformLocation(progKawaseDown, "uHalfPixel"),
            0.5f / inW * offset,
            0.5f / inH * offset
        )
        GLES31.glDispatchCompute((outW + 15) / 16, (outH + 15) / 16, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchKawaseUp(
        inTex: Int, outTex: Int, inW: Int, inH: Int, outW: Int, outH: Int, offset: Float
    ) {
        GLES31.glUseProgram(progKawaseUp)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, inTex)
        GLES31.glBindImageTexture(0, outTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progKawaseUp, "uOutSize"), outW, outH)
        GLES31.glUniform2f(
            GLES31.glGetUniformLocation(progKawaseUp, "uHalfPixel"),
            0.5f / inW * offset,
            0.5f / inH * offset
        )
        GLES31.glDispatchCompute((outW + 15) / 16, (outH + 15) / 16, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchBoxDown2x(
        inTex: Int, outTex: Int, inW: Int, inH: Int, outW: Int, outH: Int
    ) {
        GLES31.glUseProgram(progBoxDown)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, inTex)
        GLES31.glBindImageTexture(0, outTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progBoxDown, "uOutSize"), outW, outH)
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progBoxDown, "uInvInSize"), 1f / inW, 1f / inH)
        GLES31.glDispatchCompute((outW + 15) / 16, (outH + 15) / 16, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchCubicBSplineUp(
        inTex: Int, outTex: Int, inW: Int, inH: Int, outW: Int, outH: Int
    ) {
        GLES31.glUseProgram(progCubicUp)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, inTex)
        GLES31.glBindImageTexture(0, outTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progCubicUp, "uOutSize"), outW, outH)
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progCubicUp, "uInSize"), inW.toFloat(), inH.toFloat())
        GLES31.glDispatchCompute((outW + 15) / 16, (outH + 15) / 16, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchDirectDown32x(
        srcTex: Int, dstTex: Int, srcW: Int, srcH: Int, coarseW: Int, coarseH: Int
    ) {
        GLES31.glUseProgram(progDirect32)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, srcTex)
        GLES31.glBindImageTexture(0, dstTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progDirect32, "uCoarseSize"), coarseW, coarseH)
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progDirect32, "uInvSrcSize"), 1f / srcW, 1f / srcH)
        GLES31.glDispatchCompute((coarseW + 1) / 2, coarseH, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchDirectDown16x(
        srcTex: Int, dstTex: Int, srcW: Int, srcH: Int, coarseW: Int, coarseH: Int
    ) {
        GLES31.glUseProgram(progDirect16)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, srcTex)
        GLES31.glBindImageTexture(0, dstTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progDirect16, "uCoarseSize"), coarseW, coarseH)
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progDirect16, "uInvSrcSize"), 1f / srcW, 1f / srcH)
        GLES31.glDispatchCompute((coarseW + 3) / 4, coarseH, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchBnrc4Down(
        srcTex: Int, dstTex: Int, srcW: Int, srcH: Int,
        coarseW: Int, coarseH: Int, scale: Int, temporalOn: Int, frameIdx: Int
    ) {
        GLES31.glUseProgram(progBnrc4)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, srcTex)
        GLES31.glBindImageTexture(0, dstTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progBnrc4, "uCoarseSize"), coarseW, coarseH)
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progBnrc4, "uInvSrcSize"), 1f / srcW, 1f / srcH)
        GLES31.glUniform1f(GLES31.glGetUniformLocation(progBnrc4, "uScale"), scale.toFloat())
        GLES31.glUniform1i(GLES31.glGetUniformLocation(progBnrc4, "uTemporalOn"), temporalOn)
        GLES30.glUniform1ui(GLES31.glGetUniformLocation(progBnrc4, "uFrameIdx"), frameIdx)
        GLES31.glDispatchCompute((coarseW + 15) / 16, (coarseH + 15) / 16, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    private fun dispatchFusedResidualTaa(
        inTex: Int, histTex: Int, outTex: Int,
        coarseW: Int, coarseH: Int, tapSsbo: Int, numPairs: Int,
        temporalOn: Int, frameIdx: Int
    ) {
        GLES31.glUseProgram(progFusedTaa)
        GLES31.glActiveTexture(GLES31.GL_TEXTURE0)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, inTex)
        GLES31.glBindImageTexture(0, histTex, 0, false, 0, GLES31.GL_READ_ONLY, GLES30.GL_RGBA8)
        GLES31.glBindImageTexture(1, outTex, 0, false, 0, GLES31.GL_WRITE_ONLY, GLES30.GL_RGBA8)
        GLES31.glBindBufferBase(GLES31.GL_SHADER_STORAGE_BUFFER, 0, tapSsbo)
        GLES31.glUniform2i(GLES31.glGetUniformLocation(progFusedTaa, "uCoarseSize"), coarseW, coarseH)
        GLES31.glUniform2f(GLES31.glGetUniformLocation(progFusedTaa, "uInvCoarseSize"), 1f / coarseW, 1f / coarseH)
        GLES31.glUniform1i(GLES31.glGetUniformLocation(progFusedTaa, "uNumPairs"), numPairs)
        GLES31.glUniform1i(GLES31.glGetUniformLocation(progFusedTaa, "uTemporalOn"), temporalOn)
        GLES30.glUniform1ui(GLES31.glGetUniformLocation(progFusedTaa, "uFrameIdx"), frameIdx)
        GLES31.glUniform1f(GLES31.glGetUniformLocation(progFusedTaa, "uTaaAlpha"), TAA_ALPHA)
        GLES31.glUniform1f(GLES31.glGetUniformLocation(progFusedTaa, "uTaaGamma"), TAA_GAMMA)
        GLES31.glDispatchCompute((coarseW + 15) / 16, (coarseH + 15) / 16, 1)
        GLES31.glMemoryBarrier(BARRIER_ALL)
    }

    // =========================================================================
    // Texture / SSBO / Math Helpers
    // =========================================================================
    private fun createImmutableTexture(w: Int, h: Int): Int {
        val ids = IntArray(1)
        GLES31.glGenTextures(1, ids, 0)
        val tex = ids[0]
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, tex)
        GLES30.glTexStorage2D(GLES31.GL_TEXTURE_2D, 1, GLES30.GL_RGBA8, w, h)
        GLES31.glTexParameteri(GLES31.GL_TEXTURE_2D, GLES31.GL_TEXTURE_MIN_FILTER, GLES31.GL_LINEAR)
        GLES31.glTexParameteri(GLES31.GL_TEXTURE_2D, GLES31.GL_TEXTURE_MAG_FILTER, GLES31.GL_LINEAR)
        GLES31.glTexParameteri(GLES31.GL_TEXTURE_2D, GLES31.GL_TEXTURE_WRAP_S, GLES31.GL_CLAMP_TO_EDGE)
        GLES31.glTexParameteri(GLES31.GL_TEXTURE_2D, GLES31.GL_TEXTURE_WRAP_T, GLES31.GL_CLAMP_TO_EDGE)
        GLES31.glBindTexture(GLES31.GL_TEXTURE_2D, 0)
        return tex
    }

    private fun createTapSsbo(taps: FloatArray): Int {
        val ids = IntArray(1)
        GLES31.glGenBuffers(1, ids, 0)
        val bufId = ids[0]
        val byteBuf = ByteBuffer.allocateDirect(taps.size * 4).order(ByteOrder.nativeOrder())
        byteBuf.asFloatBuffer().put(taps)
        byteBuf.position(0)
        GLES31.glBindBuffer(GLES31.GL_SHADER_STORAGE_BUFFER, bufId)
        GLES31.glBufferData(GLES31.GL_SHADER_STORAGE_BUFFER, taps.size * 4, byteBuf, GLES31.GL_STATIC_DRAW)
        GLES31.glBindBuffer(GLES31.GL_SHADER_STORAGE_BUFFER, 0)
        return bufId
    }

    private fun computeResidualSigma(sigma: Float, scale: Int): Float {
        val s2 = scale.toDouble() * scale.toDouble()
        val varRem = (sigma.toDouble() * sigma.toDouble() - (s2 - 1.0) / 12.0 - s2 / 3.0) / s2
        return if (varRem > 0.01) sqrt(varRem).toFloat() else 0f
    }

    private fun buildBilinearGaussianTaps(sigma: Float): Pair<FloatArray, Int> {
        if (sigma < 0.15f) {
            return floatArrayOf(1.0f, 0.0f) to 0
        }
        val r = max(1, ceil(sigma * 3.0).toInt())
        val w = DoubleArray(r + 1)
        var sum = 0.0
        for (i in 0..r) {
            w[i] = exp(-0.5 * (i * i).toDouble() / (sigma.toDouble() * sigma.toDouble()))
            sum += if (i == 0) w[i] else 2.0 * w[i]
        }
        for (i in 0..r) w[i] /= sum

        val packed = ArrayList<Float>()
        packed.add(w[0].toFloat())
        packed.add(0.0f)
        var i = 1
        while (i <= r) {
            if (i + 1 <= r) {
                val ws = w[i] + w[i + 1]
                val off = (w[i] * i + w[i + 1] * (i + 1)) / ws
                packed.add(ws.toFloat())
                packed.add(off.toFloat())
            } else {
                packed.add(w[i].toFloat())
                packed.add(i.toFloat())
            }
            i += 2
        }
        val numPairs = packed.size / 2 - 1
        return packed.toFloatArray() to numPairs
    }

    // =========================================================================
    // Structured Logging & Live HUD Formatting
    // =========================================================================
    private fun logSuite(s: SuiteResult) {
        val tGauss = s.byName("Separable Bilinear Gaussian")
        val tKawase = s.byName("Dual Kawase")
        val tCopy = s.byName("Raw Copy")

        Log.i(TAG, "--------------------------------------------------------------------------------")
        Log.i(
            TAG,
            String.format(
                Locale.US,
                "SUITE %s | %dx%d | sigma=%.0f | scale=%dx | coarse=%dx%d | kawase=%d-lvl | GPU=%s",
                s.label, s.width, s.height, s.sigma, s.scale, s.coarseW, s.coarseH, s.kawaseLevels, gpuRenderer
            )
        )
        Log.i(
            TAG,
            String.format(
                Locale.US,
                "%-38s | %9s | %9s | %9s | %9s | %9s | %8s",
                "Algorithm", "Median ms", "Min ms", "P95 ms", "vs Gauss", "vs Kawase", "vs Copy"
            )
        )
        for (r in s.results) {
            val spGauss = if (r.medianMs > 0.0) tGauss / r.medianMs else 0.0
            val spKawase = if (r.medianMs > 0.0) tKawase / r.medianMs else 0.0
            val spCopy = if (r.medianMs > 0.0) tCopy / r.medianMs else 0.0
            Log.i(
                TAG,
                String.format(
                    Locale.US,
                    "%-38s | %9.4f | %9.4f | %9.4f | %8.1fx | %8.2fx | %7.2fx",
                    r.name, r.medianMs, r.minMs, r.p95Ms, spGauss, spKawase, spCopy
                )
            )
        }
    }

    private fun logFinalSummary() {
        val s1080 = suite1080p ?: return
        val s4k = suite4k ?: return
        val t4kGauss = s4k.byName("Separable Bilinear Gaussian")
        val t4kKawase = s4k.byName("Dual Kawase")
        val t4kSmol = s4k.byName("Smol Gaussian")
        val t4kCopy = s4k.byName("Raw Copy")
        val t4kExact = s4k.byName("HyperBlur-Exact (ZeroCopy)")
        val t4kBn4 = s4k.byName("HyperBlur BN-RC4 (Static ZeroCopy)")
        val t4kTbn4 = s4k.byName("HyperBlur T-BN-RC4 (Temporal ZeroCopy)")

        val t1080Gauss = s1080.byName("Separable Bilinear Gaussian")
        val t1080Kawase = s1080.byName("Dual Kawase")
        val t1080Tbn4 = s1080.byName("HyperBlur T-BN-RC4 (Temporal ZeroCopy)")

        Log.i(TAG, "================================================================================")
        Log.i(
            TAG,
            String.format(
                Locale.US,
                "SUMMARY_JSON={\"gpu\":\"%s\",\"vendor\":\"%s\",\"device\":\"%s %s\",\"api\":%d," +
                    "\"coarse\":\"%dx%d\"," +
                    "\"1080p_ms\":{\"copy\":%.4f,\"gauss\":%.4f,\"kawase\":%.4f,\"smol\":%.4f,\"exact_zc\":%.4f,\"bnrc4_zc\":%.4f,\"tbnrc4_zc\":%.4f}," +
                    "\"4k_ms\":{\"copy\":%.4f,\"gauss\":%.4f,\"kawase\":%.4f,\"smol\":%.4f,\"exact_zc\":%.4f,\"bnrc4_zc\":%.4f,\"tbnrc4_zc\":%.4f}," +
                    "\"speedup_1080p_tbnrc4_vs_gauss\":%.2f,\"speedup_1080p_tbnrc4_vs_kawase\":%.2f," +
                    "\"speedup_4k_tbnrc4_vs_gauss\":%.2f,\"speedup_4k_tbnrc4_vs_kawase\":%.2f,\"speedup_4k_tbnrc4_vs_copy\":%.2f}",
                gpuRenderer.replace("\"", "'"),
                gpuVendor.replace("\"", "'"),
                Build.MANUFACTURER.replace("\"", "'"),
                Build.MODEL.replace("\"", "'"),
                Build.VERSION.SDK_INT,
                s4k.coarseW, s4k.coarseH,
                s1080.byName("Raw Copy"), t1080Gauss, t1080Kawase, s1080.byName("Smol Gaussian"),
                s1080.byName("HyperBlur-Exact (ZeroCopy)"), s1080.byName("HyperBlur BN-RC4 (Static ZeroCopy)"), t1080Tbn4,
                t4kCopy, t4kGauss, t4kKawase, t4kSmol, t4kExact, t4kBn4, t4kTbn4,
                t1080Gauss / max(t1080Tbn4, 1e-6), t1080Kawase / max(t1080Tbn4, 1e-6),
                t4kGauss / max(t4kTbn4, 1e-6), t4kKawase / max(t4kTbn4, 1e-6), t4kCopy / max(t4kTbn4, 1e-6)
            )
        )
        Log.i(TAG, "BENCHMARK_COMPLETE")
        Log.i(TAG, "================================================================================")
    }

    private fun formatHud(liveFps: Double, liveMs: Double, statusNote: String?): String {
        val sb = StringBuilder()
        sb.append("HYPERBLUR — OPENGL ES 3.1 COMPUTE BENCH\n")
        sb.append("GPU: ").append(gpuRenderer).append(" (").append(Build.MODEL).append(")\n")

        if (statusNote != null) {
            sb.append(statusNote).append('\n')
        } else if (liveFps > 0.0) {
            sb.append(
                String.format(
                    Locale.US,
                    "LIVE LIQUID GLASS: %.1f FPS | T-BN-RC4 %.3f ms (120x67)\n",
                    liveFps, liveMs
                )
            )
        } else {
            sb.append("LIVE LIQUID GLASS: T-BN-RC4 + 4-Tap Cubic B-Spline\n")
        }

        val s1080 = suite1080p
        val s4k = suite4k
        if (s1080 != null && s4k != null) {
            val g4 = s4k.byName("Separable Bilinear Gaussian")
            val k4 = s4k.byName("Dual Kawase")
            sb.append("----------------------------------------------------------\n")
            sb.append(String.format(Locale.US, "%-20s %8s %8s %9s %8s\n", "Algorithm", "1080p", "4K UHD", "4K/Gauss", "4K/Kaw"))
            sb.append("----------------------------------------------------------\n")
            val shortNames = listOf(
                "Raw Copy" to "Raw Copy (BW Ceil)",
                "Separable Bilinear Gaussian" to "Sep. Gaussian",
                "Dual Kawase" to "Dual Kawase",
                "Smol Gaussian" to "Smol Gaussian",
                "HyperBlur-Exact (ZeroCopy)" to "HB-Exact (ZC)",
                "HyperBlur BN-RC4 (Static ZeroCopy)" to "HB BN-RC4 (ZC)",
                "HyperBlur T-BN-RC4 (Temporal ZeroCopy)" to "HB T-BN-RC4 (ZC)"
            )
            for ((full, short) in shortNames) {
                val m1 = s1080.byName(full)
                val m4 = s4k.byName(full)
                val sg = if (m4 > 0.0) g4 / m4 else 0.0
                val sk = if (m4 > 0.0) k4 / m4 else 0.0
                sb.append(
                    String.format(
                        Locale.US,
                        "%-20s %6.3fms %6.3fms %7.1fx %6.2fx\n",
                        short, m1, m4, sg, sk
                    )
                )
            }
        } else if (s1080 != null) {
            sb.append(
                String.format(
                    Locale.US,
                    "1080p T-BN-RC4: %.3f ms (%.1fx vs Gauss, %.2fx vs Kawase)\n",
                    s1080.byName("HyperBlur T-BN-RC4 (Temporal ZeroCopy)"),
                    s1080.byName("Separable Bilinear Gaussian") / max(s1080.byName("HyperBlur T-BN-RC4 (Temporal ZeroCopy)"), 1e-6),
                    s1080.byName("Dual Kawase") / max(s1080.byName("HyperBlur T-BN-RC4 (Temporal ZeroCopy)"), 1e-6)
                )
            )
        }
        return sb.toString().trimEnd()
    }
}
