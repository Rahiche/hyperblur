package org.hyperblur.video;

import android.os.*;
import android.view.Surface;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;
import java.util.HashMap;
import java.util.Map;

/**
 * Calls contain playback commands and timings only. All decoder and GL work
 * runs on a serial queue, with texture registration on the platform thread.
 */
public final class HyperBlurPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
  private final Handler main = new Handler(Looper.getMainLooper());
  private final Map<Long, Session> players = new HashMap<>();
  private MethodChannel channel;
  private TextureRegistry registry;
  private HandlerThread thread;
  private Handler worker;

  @Override
  public void onAttachedToEngine(FlutterPluginBinding binding) {
    registry = binding.getTextureRegistry();
    channel = new MethodChannel(binding.getBinaryMessenger(), "org.hyperblur/video");
    channel.setMethodCallHandler(this);
  }

  private final class Session implements TextureRegistry.SurfaceProducer.Callback {
    final TextureRegistry.SurfaceProducer entry;
    final Decoder decoder;
    final VideoGL gl;
    volatile Surface output;
    volatile boolean closed;

    Session(Decoder decoder, VideoGL gl) {
      this.decoder = decoder;
      this.gl = gl;
      entry = registry.createSurfaceProducer();
      entry.setSize(gl.width, gl.height);
      entry.setCallback(this);
      output = entry.getSurface();
    }
    @Override
    public void onSurfaceCleanup() {
      output = null;
      if (!closed)
        worker.post(gl::detachSurface);
    }
    @Override
    public void onSurfaceAvailable() {
      if (!closed)
        output = entry.getSurface();
    }
    void close() {
      closed = true;
      entry.setCallback(null);
      worker.post(() -> {
        gl.close();
        decoder.close();
        main.post(entry::release);
      });
    }
  }

  @Override
  public void onDetachedFromEngine(FlutterPluginBinding binding) {
    channel.setMethodCallHandler(null);
    registry = null;
    for (Session s : players.values()) s.close();
    players.clear();
    if (thread != null)
      thread.quitSafely();
    thread = null;
    worker = null;
  }

  private void fail(MethodChannel.Result result, Exception e) {
    main.post(() -> result.error("video", e.toString(), null));
  }

  @Override
  public void onMethodCall(MethodCall call, MethodChannel.Result result) {
    if (Build.VERSION.SDK_INT < 29) {
      result.error("unsupported", "Hardware verification requires Android 10 or later", null);
      return;
    }
    if (call.method.equals("open")) {
      if (thread == null) {
        thread = new HandlerThread("HyperBlur video");
        thread.start();
        worker = new Handler(thread.getLooper());
      }
      final Handler queue = worker;
      queue.post(() -> {
        Decoder decoder = new Decoder();
        try {
          decoder.open(call.argument("path"));
          VideoGL gl = new VideoGL(decoder, call);
          main.post(() -> {
            if (registry == null || queue != worker) {
              decoder.close();
              return;
            }
            try {
              Session s = new Session(decoder, gl);
              long id = s.entry.id();
              players.put(id, s);
              Map<String, Object> info = decoder.info();
              info.put("id", id);
              info.put("textureWidth", gl.width);
              info.put("textureHeight", gl.height);
              result.success(info);
            } catch (Exception e) {
              queue.post(decoder::close);
              fail(result, e);
            }
          });
        } catch (Exception e) {
          decoder.close();
          fail(result, e);
        }
      });
      return;
    }
    Long id = ((Number) call.argument("id")).longValue();
    Session s = players.get(id);
    if (call.method.equals("close")) {
      if (s != null) {
        players.remove(id);
        s.close();
      }
      result.success(null);
    } else if (s == null) {
      result.error("closed", "Unknown video texture", null);
    } else if (call.method.equals("next") || call.method.equals("rewind")) {
      worker.post(() -> {
        try {
          if (s.closed)
            throw new IllegalStateException("Closed");
          Map<String, Object> frame = null;
          if (call.method.equals("rewind")) {
            s.decoder.rewind();
          } else {
            frame = s.gl.next(s.output, call);
          }
          final Map<String, Object> value = frame;
          main.post(() -> result.success(value));
        } catch (Exception e) {
          fail(result, e);
        }
      });
    } else
      result.notImplemented();
  }
}
