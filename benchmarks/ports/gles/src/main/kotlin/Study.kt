package org.hyperblur.projection

import android.app.Activity
import android.opengl.GLES30.*
import android.opengl.GLSurfaceView
import android.os.Bundle
import android.os.PowerManager
import android.view.WindowManager
import java.nio.ByteBuffer
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.abs
import kotlin.random.Random
import org.json.JSONArray
import org.json.JSONObject

class Study : Activity(), GLSurfaceView.Renderer {
    private lateinit var view: GLSurfaceView
    private var stopped = false
    private val output = JSONObject()
    private val runs = JSONArray()
    private val quality = JSONArray()
    private val methods = listOf("dense", "sparse", "direct", "center", "quad", "project", "copy", "clear")
    private val plan = buildList {
        val rng = Random(7245)
        repeat(5) {
            addAll(methods.flatMap { m ->
                if (m == "clear") listOf(m to true) else listOf(m to true, m to false)
            }.shuffled(rng))
        }
    }
    private val timings = ArrayList<Int>()
    private val stamps = ArrayList<Long>()
    private var index = 0
    private var step = -16
    private var start = 0L
    private var initialized = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.setDecorFitsSystemWindows(false)
        requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
        val display = windowManager.defaultDisplay
        val best = display.supportedModes.filter {
            it.physicalWidth == display.mode.physicalWidth && it.physicalHeight == display.mode.physicalHeight
        }.maxByOrNull { it.refreshRate }!!
        window.attributes = window.attributes.apply {
            preferredDisplayModeId = best.modeId
            preferredRefreshRate = best.refreshRate
        }
        view = GLSurfaceView(this)
        view.setEGLContextClientVersion(3)
        view.setEGLConfigChooser(8, 8, 8, 8, 0, 0)
        view.setRenderer(this)
        setContentView(view)
        window.insetsController?.hide(android.view.WindowInsets.Type.systemBars())
    }

    private fun finishTest() {
        stopped = true
        runOnUiThread {
            if (intent.action == "com.google.intent.action.TEST_LOOP") {
                intent.data?.let { uri ->
                    contentResolver.openOutputStream(uri, "w")!!.bufferedWriter().use { it.write(output.toString()) }
                }
            }
            finish()
        }
    }

    private fun guarded(fn: () -> Unit) {
        if (stopped) return
        try { fn() } catch (t: Throwable) {
            output.put("error", t.stackTraceToString())
            android.util.Log.e("Glass", "Stopped", t)
            finishTest()
        }
    }

    private fun source(name: String) = assets.open(name).bufferedReader().use { it.readText() }

    private fun compile(type: Int, code: String): Int {
        val id = glCreateShader(type)
        glShaderSource(id, code)
        glCompileShader(id)
        val ok = IntArray(1)
        glGetShaderiv(id, GL_COMPILE_STATUS, ok, 0)
        check(ok[0] != 0) { glGetShaderInfoLog(id) }
        return id
    }

    private class Image(val w: Int, val h: Int, screen: Boolean = false) {
        val texture: Int
        val target: Int
        init {
            if (screen) {
                texture = 0
                target = 0
            } else {
                val ids = IntArray(1)
                glGenTextures(1, ids, 0)
                texture = ids[0]
                glBindTexture(GL_TEXTURE_2D, texture)
                glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, w, h)
                for (k in listOf(GL_TEXTURE_WRAP_S, GL_TEXTURE_WRAP_T))
                    glTexParameteri(GL_TEXTURE_2D, k, GL_CLAMP_TO_EDGE)
                for (k in listOf(GL_TEXTURE_MAG_FILTER, GL_TEXTURE_MIN_FILTER))
                    glTexParameteri(GL_TEXTURE_2D, k, GL_LINEAR)
                glGenFramebuffers(1, ids, 0)
                target = ids[0]
                glBindFramebuffer(GL_FRAMEBUFFER, target)
                glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0)
                check(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE)
            }
        }
        fun bind() {
            glBindFramebuffer(GL_FRAMEBUFFER, target)
            glViewport(0, 0, w, h)
        }
        fun pixels(): ByteArray {
            bind()
            val buf = ByteBuffer.allocateDirect(w * h * 4)
            glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, buf)
            return ByteArray(buf.capacity()).also { buf.get(it) }
        }
    }

    private val shaders = HashMap<String, Int>()
    private val locations = HashMap<Int, MutableMap<String, Int>>()
    private var program = 0

    private fun use(key: String, image: Image) {
        program = shaders.getValue(key)
        glUseProgram(program)
        image.bind()
    }
    private fun loc(key: String) = locations.getValue(program).getOrPut(key) {
        glGetUniformLocation(program, key)
    }
    private fun tex(name: String, unit: Int, image: Image) {
        glActiveTexture(GL_TEXTURE0 + unit)
        glBindTexture(GL_TEXTURE_2D, image.texture)
        glUniform1i(loc(name), unit)
    }
    private fun draw() = glDrawArrays(GL_TRIANGLES, 0, 3)

    private lateinit var screen: Image
    private lateinit var a: Image
    private lateinit var b: Image
    private lateinit var a8: Image
    private lateinit var b8: Image
    private lateinit var a32: Image
    private lateinit var b32: Image
    private lateinit var grid: Image
    private lateinit var field: Image
    private lateinit var full: Image
    private lateinit var small: Image
    private lateinit var stats: Image
    private lateinit var horizontal: Image
    private lateinit var sheet: Image

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) = guarded {
        output.put("renderer", glGetString(GL_RENDERER)).put("version", glGetString(GL_VERSION))
        glDisable(GL_DITHER)
        val vertex = compile(GL_VERTEX_SHADER, """#version 300 es
void main(){
  vec2 xy=vec2(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.);
  gl_Position=vec4(xy,0.,1.);
}""")
        val programs=if(videoMode)
            listOf("block","sparse","atlas","extblock","extsparse","extmirror","lattice","external","blit","pair.frag","scatter","fast","scatterRGB","half","decimate")
        else listOf("scenes","wipe","block","sparse","direct","moments","blend","project","means","atlas","present")
        for (name in programs) {
            val p = glCreateProgram()
            glAttachShader(p, if(name=="fast") compile(GL_VERTEX_SHADER,source("fast.vert")) else if(name=="pair.frag") compile(GL_VERTEX_SHADER,source("pair.vert")) else vertex)
            glAttachShader(p, compile(GL_FRAGMENT_SHADER, source(name)))
            glLinkProgram(p)
            val ok = IntArray(1)
            glGetProgramiv(p, GL_LINK_STATUS, ok, 0)
            check(ok[0] != 0) { name + glGetProgramInfoLog(p) }
            shaders[name] = p
            locations[p] = HashMap()
        }
    }

    private fun size() = glUniform2f(loc("u_size"), screen.w.toFloat(), screen.h.toFloat())
    private fun pair() {
        size()
        tex("u_a", 0, a)
        tex("u_b", 1, b)
        tex("u_mask", 2, field)
    }

    private fun reduce(src: Image, dst: Image, first: Boolean) {
        use("block", dst)
        glUniform4f(loc("u_params"), src.w.toFloat(), src.h.toFloat(), if(first) 8f else 4f, if(first) 8f else 0f)
        tex("u_image", 0, src)
        draw()
    }
    private fun timed(fn: () -> Unit): Int {
        val start = System.nanoTime()
        fn()
        glFinish()
        return ((System.nanoTime() - start) / 1000).toInt()
    }

    private var pendingW = 0
    private var pendingH = 0
    private var stable = 0

    override fun onSurfaceChanged(gl: GL10?, w: Int, h: Int) = guarded {
        pendingW = w
        pendingH = h
        stable = 0
        if (initialized) check(screen.w == w && screen.h == h)
    }

    private fun initialize(width: Int, height: Int) {
        val w=if(videoMode) minOf(width,1920) else width
        val h=if(videoMode) minOf(height,1080) else height
        left=(width-w)/2
        bottom=(height-h)/2
        check(w >= h) { "Expected landscape surface, got $w by $h" }
        android.util.Log.i("Glass","Preparing $w x $h")
        output.put("width", width).put("height", height)
        val x = (w+31)/32+4
        val y = (h+31)/32+4
        screen = Image(width,height,true)
        full = Image(w,h)
        grid = Image(x,y)
        small = Image(4*x,4*y)
        if (stages) {
            half = Image(16*x,16*y)
            quarter = Image(8*x,8*y)
        }
        horizontal = Image(x,y*5)
        sheet = Image(x,y*5)
        if (!videoMode) initializeLayers(w,h,x,y)
        use("atlas",horizontal)
        val taps = source("taps").split(" ").map { it.toFloat() }.toFloatArray()
        for (i in 0..4) for ((j,band) in listOf("a","b","c").withIndex()) {
            glUniform4fv(loc("u_$band$i"),1,taps,12*i+4*j)
        }
        initialized = true
        if (videoMode) {
            glBindFramebuffer(GL_FRAMEBUFFER,0)
            glClear(GL_COLOR_BUFFER_BIT)
            prepareVideo()
            return
        }
        validate()
        check(glGetError()==GL_NO_ERROR)
        output.put("runs",runs).put("quality",quality)
    }

    private fun initializeLayers(w:Int,h:Int,x:Int,y:Int) {
        a = Image(w,h)
        b = Image(w,h)
        field = Image(x-3,y-3)
        stats = Image(5*x,y)
        val rows = Image(3*x,h)
        a8 = Image(4*x,4*y)
        b8 = Image(4*x,4*y)
        a32 = Image(x,y)
        b32 = Image(x,y)
        for ((i,img) in listOf(a,b).withIndex()) {
            use("scenes",img)
            size()
            glUniform1f(loc("u_time"),1f)
            glUniform1f(loc("u_scene"),2f*i)
            draw()
        }
        glFinish()
        output.put("setupUs",timed {
            use("moments",rows)
            size()
            glUniform1f(loc("u_vertical"),0f)
            tex("u_a",0,a)
            tex("u_b",1,b)
            draw()
            use("moments",stats)
            glUniform1f(loc("u_vertical"),1f)
            tex("u_a",0,rows)
            tex("u_b",1,rows)
            draw()
        })
        output.put("meansUs",timed {
            reduce(a,a8,true)
            reduce(b,b8,true)
            reduce(a8,a32,false)
            reduce(b8,b32,false)
        })
    }

    private fun filterGrid() {
        for (axis in 0..1) {
            use("atlas",if(axis==0) horizontal else sheet)
            glUniform4f(loc("u_layout"),grid.w.toFloat(),grid.h.toFloat(),5f,axis.toFloat())
            tex("u_source",0,if(axis==0) grid else horizontal)
            draw()
        }
    }

    private fun frame(key: String, t: Float, show: Boolean, noise: Boolean=false) {
        use("wipe",field)
        glUniform2f(loc("u_extent"),screen.w.toFloat(),screen.h.toFloat())
        glUniform1f(loc("u_time"),t)
        glUniform1f(loc("u_mode"),if(noise) 2f else 0f)
        draw()
        val capture = key=="dense" || key=="copy" || key=="sparse"
        if (capture) {
            use("blend",full)
            pair()
            glUniform1f(loc("u_linear"),1f)
            draw()
        }
        when (key) {
            "dense" -> {
                reduce(full,small,true)
                reduce(small,grid,false)
            }
            "direct", "sparse" -> {
                use(key,grid)
                size()
                tex("u_src",0,if(capture) full else a)
                if (!capture) {
                    tex("u_b",1,b)
                    tex("u_mask",2,field)
                }
                glUniform1f(loc("u_pattern"),3f)
                draw()
            }
            "center", "quad" -> {
                val quad = key=="quad"
                use("means",grid)
                size()
                tex("u_a",0,if(quad) a8 else a32)
                tex("u_b",1,if(quad) b8 else b32)
                tex("u_mask",2,field)
                glUniform1f(loc("u_count"),if(quad) 4f else 1f)
                draw()
            }
            "project", "copy" -> {
                use("project",grid)
                size()
                tex("u_stats",0,stats)
                tex("u_mask",1,field)
                draw()
            }
            "clear" -> Unit
            else -> error(key)
        }
        if (key!="clear") filterGrid()
        if (show) {
            use("present",screen)
            pair()
            if(capture) tex("u_a",0,full)
            tex("u_sheet",3,sheet)
            glUniform1f(loc("u_copy"),if(capture) 1f else 0f)
            glUniform1f(loc("u_clear"),if(key=="clear") 1f else 0f)
            glUniform1f(loc("u_time"),t)
            draw()
        }
    }

    private fun errors(reference: ByteArray, value: ByteArray): JSONArray {
        var peak = 0
        var total = 0L
        var count = 0
        for (i in reference.indices) {
            if(i%4==3) continue
            val d = abs((reference[i].toInt() and 255) - (value[i].toInt() and 255))
            peak = maxOf(peak,d)
            total += d
            count++
        }
        return JSONArray(listOf(peak,total,count))
    }

    private fun validate() {
        for (i in 0..11) {
            val noise = i>=8
            val t = i*.125f
            frame("dense",t,true,noise)
            val ref = sheet.pixels()
            val displayed = if(i==0 || i==5) screen.pixels() else null
            val row = JSONObject()
            for (key in methods) {
                frame(key,t,true,noise)
                if (key!="clear") row.put(key,errors(ref,sheet.pixels()))
                if (displayed!=null) row.put("screen_$key",errors(displayed,screen.pixels()))
            }
            quality.put(row)
        }
    }

    override fun onDrawFrame(gl: GL10?) = guarded {
        if (!initialized) {
            stable++
            if (stable >= 24) initialize(pendingW,pendingH)
            return@guarded
        }
        if(videoMode){
            liveVideo()
            return@guarded
        }
        val (key,show) = plan[index]
        val t = (step+16)/60f
        glFinish()
        val stamp = System.nanoTime()
        val us = timed { frame(key,t,show) }
        check(glGetError()==GL_NO_ERROR)
        if(step>=0) {
            if(step==0) start=stamp
            stamps.add((stamp-start)/1000)
            timings.add(us)
        }
        step++
        if(step==84) {
            runs.put(JSONObject().put("method",key).put("display",show)
                .put("thermal",getSystemService(PowerManager::class.java).currentThermalStatus)
                .put("rate",windowManager.defaultDisplay.refreshRate.toDouble())
                .put("elapsedUs",JSONArray(timings)).put("startsUs",JSONArray(stamps)))
            timings.clear()
            stamps.clear()
            step=-16
            index++
            android.util.Log.i("Glass","$index / ${plan.size}")
            if(index==plan.size) finishTest()
        }
    }

    private val videoMode by lazy { assets.list("")!!.contains("reel.mp4") }
    private lateinit var decoder: Decoder
    private val split by lazy { assets.list("")!!.contains("split") }
    private lateinit var half: Image
    private lateinit var quarter: Image
    private val stages by lazy { assets.list("")!!.contains("stages") }
    private val videoMethods by lazy { if (stages)
        listOf("copyDense", "copy16", "dense", "halfDense", "quarterDense", "mirror", "split32", "copySplit32", "split16", "splitGrid", "clear")
        else if (split)
        listOf("copyDense", "copy16", "dense", "minimax", "mirror", "split16", "split32", "splitGrid", "clear")
        else listOf("copyDense", "copy16", "dense", "minimax", "mirror", "lattice", "clear") }
    private val videoPlan by lazy {
        val rng=Random(if(stages) 1459 else 1420)
        buildList {
            repeat(3) {
                val arms=videoMethods.flatMap { listOf(it to true,it to false) }.toMutableList()
                if(stages) arms.addAll(videoMethods.filter { it!="clear" }.map { ("prep/"+it) to true })
                addAll(arms.shuffled(rng))
            }
        }
    }
    private val latch = ArrayList<Int>()
    private val pts = ArrayList<Long>()
    private var number=0
    private var left=0
    private var bottom=0

    private fun videoDraw(method: String, t: Float) {
        val key=method.removePrefix("prep/")
        val w=full.w.toFloat()
        val h=full.h.toFloat()
        fun extent() = glUniform2f(loc("u_size"),w,h)
        fun external(){
            glActiveTexture(GL_TEXTURE3)
            glBindTexture(android.opengl.GLES11Ext.GL_TEXTURE_EXTERNAL_OES,decoder.texture)
            glUniform1i(loc("u_frame"),3)
            glUniformMatrix4fv(loc("u_matrix"),1,false,decoder.matrix,0)
            glUniform2f(loc("u_extent"),w,h)
        }
        val copy=key.startsWith("copy")
        val display=if(split) "fast" else "external"
        if(copy) {
            use(display,full)
            external()
            extent()
            glUniform2f(loc("u_start"),0f,0f)
            draw()
        }
        when(key){
            "copyDense","dense"->{
                if(copy) reduce(full,small,true) else {
                    use("extblock",small)
                    external()
                    glUniform4f(loc("u_params"),w,h,8f,8f)
                    draw()
                }
                reduce(small,grid,false)
            }
            "copy16","minimax"->{
                use(if(copy) "sparse" else "extsparse",grid)
                if(copy) tex("u_src",0,full) else external()
                extent()
                glUniform1f(loc("u_pattern"),3f)
                draw()
            }
            "halfDense"->{
                use("half",half)
                external()
                draw()
                reduce(half,small,false)
                reduce(small,grid,false)
            }
            "quarterDense"->{
                use("extblock",quarter)
                external()
                glUniform4f(loc("u_params"),w,h,4f,16f)
                draw()
                use("decimate",small)
                tex("u_src",0,quarter)
                glUniform2f(loc("u_dst"),small.w.toFloat(),small.h.toFloat())
                draw()
                reduce(small,grid,false)
            }
            "split16","split32","splitGrid","copySplit32"->{
                use(if(copy) "scatterRGB" else "scatter",small)
                if(copy) {
                    tex("u_frame",0,full)
                    glUniform2f(loc("u_extent"),w,h)
                } else external()
                glUniform1i(loc("u_kind"),if(key=="split16") 0 else if(key=="split32" || copy) 1 else 2)
                draw()
                reduce(small,grid,false)
            }
            "mirror","lattice"->{
                use(if(key=="mirror") "extmirror" else "lattice",grid)
                external()
                if(key=="mirror"){
                    extent()
                    glUniform2f(loc("u_view"),w,h)
                    glUniform2f(loc("u_origin"),0f,0f)
                }
                draw()
            }
            "clear"->Unit
            else->error(key)
        }
        if(key!="clear") filterGrid()
        if(method.startsWith("prep/")) return
        use(if(copy) "blit" else display,screen)
        glViewport(left,bottom,full.w,full.h)
        if(copy) tex("u_src",0,full) else external()
        extent()
        glUniform2f(loc("u_start"),left.toFloat(),bottom.toFloat())
        draw()
        use("pair.frag",screen)
        glViewport(left,bottom,full.w,full.h)
        glUniform1f(loc("u_time"),t)
        glUniform1f(loc("u_clear"),if(key=="clear") 1f else 0f)
        glUniform2f(loc("u_start"),left.toFloat(),bottom.toFloat())
        extent()
        tex("u_sheet",0,sheet)
        glEnable(GL_BLEND)
        glBlendFunc(GL_ONE,GL_ONE_MINUS_SRC_ALPHA)
        glDrawArraysInstanced(GL_TRIANGLE_STRIP,0,4,50)
        glDisable(GL_BLEND)
    }

    private fun prepareVideo() {
        decoder=Decoder(this)
        output.put("decoder",decoder.name).put("hardware",decoder.hardware)
            .put("videoWidth",full.w).put("videoHeight",full.h)
        val prior=HashMap<String,IntArray>()
        var prev: ByteArray?=null
        for(i in 0..127) {
            decoder.next(i)
            if(i%8 !in setOf(0,1,7)) continue
            val t=i/30f
            videoDraw("copyDense",t)
            val ref=sheet.pixels()
            val displayed=if(i in listOf(8,32,64,96)) screen.pixels() else null
            val row=JSONObject().put("frame",i)
            if(prev!=null)row.put("change",errors(prev,ref))
            prev=ref
            for(key in videoMethods) {
                videoDraw(key,t)
                if(key!="clear"){
                    val sample=sheet.pixels()
                    val delta=prior.getOrPut(key){IntArray(ref.size)}
                    var maxStep=0
                    var sumStep=0L
                    for(j in ref.indices){
                        if(j%4==3) continue
                        val d=(sample[j].toInt() and 255)-(ref[j].toInt() and 255)
                        val step=if(i%8==1 || i%8==0 && i>0) abs(d-delta[j]) else 0
                        maxStep=maxOf(maxStep,step)
                        sumStep+=step
                        delta[j]=d
                    }
                    row.put(key,errors(ref,sample).put(maxStep).put(sumStep))
                }
                if(displayed!=null)row.put("screen_"+key,errors(displayed,screen.pixels()))
            }
            quality.put(row)
        }
        glFinish()
        check(glGetError()==GL_NO_ERROR)
        output.put("runs",runs).put("quality",quality)
    }

    private fun liveVideo() {
        val (key,sync)=videoPlan[index]
        if(number==0 || sync) glFinish()
        val stamp=System.nanoTime()
        val time=decoder.next(number)
        val acquired=System.nanoTime()
        videoDraw(key,number/30f)
        if(sync || number==127) glFinish()
        val elapsed=System.nanoTime()-acquired
        check(glGetError()==GL_NO_ERROR)
        if(number>=16) {
            if(number==16) start=stamp
            stamps.add((stamp-start)/1000)
            pts.add(time)
            timings.add((elapsed/1000).toInt())
            latch.add(((acquired-stamp)/1000).toInt())
        }
        number++
        if(number==128) {
            runs.put(JSONObject().put("method",key).put("sync",sync)
                .put("thermal",getSystemService(PowerManager::class.java).currentThermalStatus)
                .put("rate",windowManager.defaultDisplay.refreshRate.toDouble())
                .put("elapsedUs",JSONArray(timings)).put("startsUs",JSONArray(stamps))
                .put("latchUs",JSONArray(latch)).put("ptsUs",JSONArray(pts)))
            timings.clear(); stamps.clear(); latch.clear(); pts.clear()
            number=0
            index++
            android.util.Log.i("Glass","$index / ${videoPlan.size}")
            if(index==videoPlan.size) {
                decoder.close()
                finishTest()
            }
        }
    }
}
