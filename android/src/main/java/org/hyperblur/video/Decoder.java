package org.hyperblur.video;

import android.graphics.SurfaceTexture;
import android.media.*;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import java.io.FileInputStream;
import java.nio.ByteBuffer;
import java.util.*;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;

/** One output release and one external texture latch per frame. */
final class Decoder {
  private final MediaExtractor extractor = new MediaExtractor();
  private final MediaCodec.BufferInfo output = new MediaCodec.BufferInfo();
  private final Semaphore available = new Semaphore(0);
  private MediaFormat format;
  private MediaCodec codec;
  private SurfaceTexture texture;
  private Surface surface;
  private String decoderName;
  private boolean inputEnd, ended;
  int w, h;
  long pts;
  final float[] transform = new float[16];

  void open(String path) throws Exception {
    try (FileInputStream file = new FileInputStream(path)) {
      extractor.setDataSource(file.getFD());
    }
    for (int i = 0; i < extractor.getTrackCount(); ++i) {
      MediaFormat f = extractor.getTrackFormat(i);
      if ("video/avc".equals(f.getString(MediaFormat.KEY_MIME))) {
        format = f;
        extractor.selectTrack(i);
        break;
      }
    }
    if (format == null)
      throw new IllegalArgumentException("Expected local AVC video");
    w = format.getInteger(MediaFormat.KEY_WIDTH);
    h = format.getInteger(MediaFormat.KEY_HEIGHT);
    if (format.getInteger(MediaFormat.KEY_ROTATION, 0) != 0 || (w | h) % 2 != 0
        || format.getInteger(MediaFormat.KEY_COLOR_TRANSFER, 3) > 5)
      throw new IllegalArgumentException("Use upright even-sized SDR video");
    for (MediaCodecInfo info : new MediaCodecList(MediaCodecList.REGULAR_CODECS).getCodecInfos()) {
      if (!info.isEncoder() && info.isHardwareAccelerated()
          && Arrays.asList(info.getSupportedTypes()).contains("video/avc")
          && info.getCapabilitiesForType("video/avc").isFormatSupported(format)) {
        decoderName = info.getName();
        break;
      }
    }
    if (decoderName == null)
      throw new IllegalStateException("No hardware AVC decoder for this file");
  }

  Map<String, Object> info() {
    Map<String, Object> m = new HashMap<>();
    m.put("width", w);
    m.put("duration",
        format.containsKey(MediaFormat.KEY_DURATION) ? format.getLong(MediaFormat.KEY_DURATION)
                                                     : 0L);
    m.put("height", h);
    m.put("fps", format.getInteger(MediaFormat.KEY_FRAME_RATE, 30));
    m.put("decoder", decoderName);
    m.put("hardware", true);
    return m;
  }

  void start(int name) throws Exception {
    texture = new SurfaceTexture(name);
    texture.setOnFrameAvailableListener(
        t -> available.release(), new Handler(Looper.getMainLooper()));
    surface = new Surface(texture);
    codec = MediaCodec.createByCodecName(decoderName);
    if (!codec.getCodecInfo().isHardwareAccelerated())
      throw new IllegalStateException("Software decoder");
    codec.configure(format, surface, null, 0);
    codec.start();
  }

  // One outstanding codec buffer at most. Latch only on demand so that
  // image coordinates and the presentation timestamp always travel together.
  boolean ready;
  private long discardBefore = Long.MIN_VALUE;
  long queuedUs, signalUs, latchUs;
  private Exception preloadFailure;

  void preload() {
    if (ready || ended || preloadFailure != null)
      return;
    try {
      prepare();
    } catch (Exception e) {
      preloadFailure = e;
    }
  }

  boolean next() throws Exception {
    if (preloadFailure != null)
      throw preloadFailure;
    if (!ready && !prepare())
      return false;
    ready = false;
    long start = System.nanoTime();
    texture.updateTexImage();
    texture.getTransformMatrix(transform);
    if (texture.getTimestamp() / 1000 != pts)
      throw new IllegalStateException(
          "Unexpected video timestamp " + texture.getTimestamp() / 1000 + " vs " + pts);
    latchUs = (System.nanoTime() - start) / 1000;
    return true;
  }

  private boolean prepare() throws Exception {
    long start = System.nanoTime();
    if (ended)
      return false;
    long deadline = System.nanoTime() + 5_000_000_000L;
    while (System.nanoTime() < deadline) {
      while (!inputEnd) {
        int i = codec.dequeueInputBuffer(0);
        if (i < 0)
          break;
        ByteBuffer buf = codec.getInputBuffer(i);
        buf.clear();
        int n = extractor.readSampleData(buf, 0);
        if (n < 0) {
          inputEnd = true;
          codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
        } else {
          codec.queueInputBuffer(i, 0, n, extractor.getSampleTime(), 0);
          extractor.advance();
        }
      }
      int index = codec.dequeueOutputBuffer(output, 2000);
      if (index < 0)
        continue;
      ended = (output.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0;
      if (output.size == 0) {
        codec.releaseOutputBuffer(index, false);
        if (ended)
          return false;
        continue;
      }
      if (output.presentationTimeUs < discardBefore && !ended) {
        codec.releaseOutputBuffer(index, false);
        continue;
      }
      discardBefore = Long.MIN_VALUE;
      pts = output.presentationTimeUs;
      codec.releaseOutputBuffer(index, true);
      long release = System.nanoTime();
      queuedUs = (release - start) / 1000;
      if (!available.tryAcquire(3, TimeUnit.SECONDS))
        throw new IllegalStateException("No surface frame");
      signalUs = (System.nanoTime() - release) / 1000;
      ready = true;
      return true;
    }
    throw new IllegalStateException("Decoder timeout");
  }

  void rewind() {
    seek(0);
  }

  void seek(long us) {
    // Releasing codec output already queued a frame, and consumed the
    // availability signal. Drain that buffer before flushing. Otherwise a
    // subsequent release can replace it without generating a fresh signal.
    if (ready) {
      texture.updateTexImage();
      ready = false;
    }
    if (codec != null)
      codec.flush();
    extractor.seekTo(us, MediaExtractor.SEEK_TO_PREVIOUS_SYNC);
    discardBefore = us;
    ready = ended = inputEnd = false;
    preloadFailure = null;
  }

  void close() {
    if (codec != null)
      codec.release();
    if (surface != null)
      surface.release();
    if (texture != null)
      texture.release();
    extractor.release();
  }
}
