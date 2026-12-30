package org.hyperblur.projection

import android.content.Context
import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.opengl.GLES11Ext.GL_TEXTURE_EXTERNAL_OES
import android.opengl.GLES30.*
import android.os.Handler
import android.os.Looper
import android.view.Surface
import java.io.File
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit

/** One texture latch per decoded output. No seek, RGB conversion or CPU pixel upload in the app. */
internal class Decoder(context: Context) {
    private val input = MediaExtractor()
    private val codec: MediaCodec
    private val surface: Surface
    private val frame: SurfaceTexture
    private val ready = Semaphore(0)
    private val buffer = MediaCodec.BufferInfo()
    private var queued = 0
    private var consumed = 0
    val texture: Int
    val matrix = FloatArray(16)
    val name get() = codec.name
    val hardware get() = codec.codecInfo.isHardwareAccelerated

    init {
        val file = File(context.cacheDir,"reel.mp4")
        context.assets.open("reel.mp4").use { src ->
            file.outputStream().use { dst -> src.copyTo(dst) }
        }
        input.setDataSource(file.absolutePath)
        val format = input.getTrackFormat(0)
        input.selectTrack(0)
        check(format.getInteger(MediaFormat.KEY_WIDTH)==1920 && format.getInteger(MediaFormat.KEY_HEIGHT)==1080)
        val ids=IntArray(1)
        glGenTextures(1,ids,0)
        texture=ids[0]
        glBindTexture(GL_TEXTURE_EXTERNAL_OES,texture)
        for (k in listOf(GL_TEXTURE_WRAP_S,GL_TEXTURE_WRAP_T))
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES,k,GL_CLAMP_TO_EDGE)
        for (k in listOf(GL_TEXTURE_MAG_FILTER,GL_TEXTURE_MIN_FILTER))
            glTexParameteri(GL_TEXTURE_EXTERNAL_OES,k,GL_LINEAR)
        frame=SurfaceTexture(texture)
        frame.setOnFrameAvailableListener({ready.release()},Handler(Looper.getMainLooper()))
        surface=Surface(frame)
        codec=MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
        codec.configure(format,surface,null,0)
        codec.start()
    }

    private fun stamp(i: Int) = 100000L+i*1000000L/30
    fun next(expected: Int): Long {
        check(consumed%128==expected)
        val deadline=System.nanoTime()+5_000_000_000L
        while(System.nanoTime()<deadline) {
            while(queued-consumed<16) {
                val i=codec.dequeueInputBuffer(0)
                if (i<0) break
                val dst=codec.getInputBuffer(i)!!
                dst.clear()
                val n=input.readSampleData(dst,0)
                check(n>0)
                codec.queueInputBuffer(i,0,n,stamp(queued),0)
                queued++
                if (!input.advance()){
                    check(queued%128==0)
                    input.seekTo(0L,MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                }
            }
            val i=codec.dequeueOutputBuffer(buffer,2000)
            if(i<0) continue
            check(buffer.presentationTimeUs==stamp(consumed)) { "Skipped frame $consumed" }
            codec.releaseOutputBuffer(i,true)
            check(ready.tryAcquire(3,TimeUnit.SECONDS)) { "No video frame" }
            frame.updateTexImage()
            frame.getTransformMatrix(matrix)
            val timestamp=frame.timestamp
            check(timestamp/1000==stamp(consumed)) { "Latch timestamp $timestamp for $consumed" }
            consumed++
            return timestamp/1000
        }
        error("Decoder timeout $queued/$consumed")
    }
    fun close(){
        codec.stop()
        codec.release()
        input.release()
        surface.release()
        frame.release()
        glDeleteTextures(1,intArrayOf(texture),0)
    }
}
