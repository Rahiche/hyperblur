package org.hyperblur.video;

import static android.opengl.EGL14.*;
import static android.opengl.GLES11Ext.GL_TEXTURE_EXTERNAL_OES;
import static android.opengl.GLES30.*;

import android.opengl.*;
import android.view.Surface;
import io.flutter.plugin.common.MethodCall;
import java.nio.ByteBuffer;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

final class VideoGL {
  final int width, height;
  private final Decoder decoder;
  private final int gw, gh;
  private final boolean compact, panel;
  private final String reduction;
  private int small, down, fold, step;
  private final float[] taps;
  private final float[] bounds = new float[4];
  private final float radius;
  private EGLDisplay display;
  private EGLConfig config;
  private EGLContext context;
  private EGLSurface target;
  private Surface owner;
  private int external, fbo, grid, tmp, blur, copy;
  private int convert, reduce, reduceRGB, horizontal, vertical, finalDirect, finalRGB;
  private ByteBuffer a, b;

  VideoGL(Decoder d, MethodCall call) {
    decoder = d;
    reduction = call.argument("androidReduction");
    compact = "compact".equals(call.argument("mode"));
    panel = "panel".equals(call.argument("mode"));
    gw = (d.w + 7) / 8;
    gh = (d.h + 7) / 8;
    if (compact && (d.w % 8 != 0 || d.h % 8 != 0))
      throw new IllegalArgumentException("Compact dimensions must be divisible by eight");
    width = compact ? gw : d.w;
    height = compact ? gh : d.h;
    taps = call.argument("taps");
    if (taps.length != 38)
      throw new IllegalArgumentException("Expected nineteen tap pairs");
    float r = ((Number) call.argument("radius")).floatValue();
    List<Number> rect = call.argument("rect");
    for (int i = 0; i < 4; i++) bounds[i] = rect.get(i).floatValue();
    radius =
        Math.min(r, .5f * Math.min((bounds[2] - bounds[0]) * d.w, (bounds[3] - bounds[1]) * d.h));
  }

  private static final String VERTEX = """
        #version 300 es
        out highp vec2 uv;
        void main(){
            uv=vec2((gl_VertexID<<1)&2,gl_VertexID&2);
            gl_Position=vec4(uv*2.-1.,0.,1.);
        }
        """;
  private static final String HEADER = """
        precision highp float;
        precision highp sampler2D;
        in highp vec2 uv;
        out vec4 color;
        uniform vec2 extent;
        uniform vec2 cells;
        """;
  private static final String FROM_DECODER = """
        uniform highp samplerExternalOES source;
        uniform mat4 transform;
        vec4 video(vec2 p){
            return texture(source,(transform*vec4(p,0.,1.)).xy);
        }
        """;
  private static final String FROM_COPY = """
        uniform sampler2D source;
        vec4 video(vec2 p){ return texture(source,p); }
        """;
  private static final String REDUCE = """
        void main(){
            vec2 p=floor(gl_FragCoord.xy)*8.+1.;
            vec4 s=vec4(0.);
            for(int y=0;y<4;y++)for(int x=0;x<4;x++){
                s+=video(min(p+2.*vec2(x,y),extent-.5)/extent);
            }
            color=s/16.;
        }
        """;
  // Keep the external decoder lookup at one per fragment. The dense
  // path covers all four pixels of each 2x2 input footprint. The optional
  // 4x4 path distributes four 2x2 subregions over a repeating 2x2 pattern.
  private static final String STRATIFIED = """
        void main(){
            vec2 t=floor(gl_FragCoord.xy);
            vec2 o=mod(t,2.);
            o.y=mod(o.x+o.y,2.);
            color=video(min(t*4.+1.+2.*o,extent-.5)/extent);
        }
        """;
  private static final String FOLD = """
        uniform sampler2D grid;
        void main(){
            vec2 p=floor(gl_FragCoord.xy)*8.;
            #ifdef SPARSE
            color=texture(grid,(p+4.)/extent);
            #else
            color=(texture(grid,(p+vec2(2.,2.))/extent)+texture(grid,(p+vec2(6.,2.))/extent)
                  +texture(grid,(p+vec2(2.,6.))/extent)+texture(grid,(p+vec2(6.,6.))/extent))*.25;
            #endif
        }
        """;
  private static final String FILTER = """
        uniform sampler2D grid;
        uniform vec2 taps[19];
        uniform vec2 axis;
        void main(){
            vec4 s=texture(grid,uv)*taps[0].y;
            for(int i=1;i<19;i++){
                if(taps[i].y==0.) break;
                vec2 delta=axis*taps[i].x;
                s+=(texture(grid,uv+delta)+texture(grid,uv-delta))*taps[i].y;
            }
            color=s;
        }
        """;
  private static final String FINISH = """
        uniform sampler2D grid;
        uniform vec4 rect;
        uniform float radius;
        void main(){
            vec4 blur=texture(grid,uv*extent/(8.*cells));
            #ifdef PANEL
            vec2 point=vec2(uv.x,1.-uv.y);
            vec2 d=abs((point-.5*(rect.xy+rect.zw))*extent)-.5*(rect.zw-rect.xy)*extent+radius;
            float dist=length(max(d,0.))+min(max(d.x,d.y),0.)-radius;
            color=mix(blur,video(uv),smoothstep(-.5,.5,dist));
            #else
            color=blur;
            #endif
        }
        """;

  private static int compile(int type, String code) {
    int s = glCreateShader(type);
    glShaderSource(s, code);
    glCompileShader(s);
    int[] status = new int[1];
    glGetShaderiv(s, GL_COMPILE_STATUS, status, 0);
    if (status[0] == 0)
      throw new IllegalStateException(glGetShaderInfoLog(s));
    return s;
  }
  private int program(boolean oes, String body) {
    int v = compile(GL_VERTEX_SHADER, VERTEX);
    int f = compile(GL_FRAGMENT_SHADER,
        "#version 300 es\n" + (oes ? "#extension GL_OES_EGL_image_external_essl3 : require\n" : "")
            + HEADER + (oes ? FROM_DECODER : FROM_COPY) + body);
    int p = glCreateProgram();
    glAttachShader(p, v);
    glAttachShader(p, f);
    glLinkProgram(p);
    glDeleteShader(v);
    glDeleteShader(f);
    int[] status = new int[1];
    glGetProgramiv(p, GL_LINK_STATUS, status, 0);
    if (status[0] == 0)
      throw new IllegalStateException(glGetProgramInfoLog(p));
    glUseProgram(p);
    glUniform1i(glGetUniformLocation(p, "source"), 0);
    glUniform1i(glGetUniformLocation(p, "grid"), 1);
    glUniform2f(glGetUniformLocation(p, "extent"), decoder.w, decoder.h);
    glUniform2f(glGetUniformLocation(p, "cells"), gw, gh);
    glUniform4fv(glGetUniformLocation(p, "rect"), 1, bounds, 0);
    glUniform1f(glGetUniformLocation(p, "radius"), radius);
    glUniform2fv(glGetUniformLocation(p, "taps[0]"), 19, taps, 0);
    return p;
  }
  private int texture(int type, int w, int h) {
    int[] id = new int[1];
    glGenTextures(1, id, 0);
    glBindTexture(type, id[0]);
    glTexParameteri(type, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(type, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glTexParameteri(type, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(type, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    if (type == GL_TEXTURE_2D)
      glTexStorage2D(type, 1, GL_RGBA8, w, h);
    return id[0];
  }
  private void eglCheck(boolean success) {
    if (!success)
      throw new IllegalStateException("EGL failed: " + eglGetError());
  }
  private void init(Surface output) throws Exception {
    if (output == null || !output.isValid())
      throw new IllegalStateException("Flutter surface unavailable");
    if (context == null) {
      display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
      eglCheck(eglInitialize(display, null, 0, null, 0));
      int[] attrs = {EGL_SURFACE_TYPE, EGL_WINDOW_BIT, EGL_RENDERABLE_TYPE, 0x40, EGL_RED_SIZE, 8,
          EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE};
      EGLConfig[] choices = new EGLConfig[1];
      int[] n = new int[1];
      eglCheck(eglChooseConfig(display, attrs, 0, choices, 0, 1, n, 0) && n[0] > 0);
      config = choices[0];
      context = eglCreateContext(
          display, config, EGL_NO_CONTEXT, new int[] {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE}, 0);
      eglCheck(context != EGL_NO_CONTEXT);
    }
    if (owner != output) {
      detachSurface();
      target = eglCreateWindowSurface(display, config, output, new int[] {EGL_NONE}, 0);
      eglCheck(target != EGL_NO_SURFACE);
      owner = output;
    }
    eglCheck(eglMakeCurrent(display, target, target, context));
    if (external != 0)
      return;
    glDisable(GL_DITHER);
    int[] ids = new int[1];
    glGenFramebuffers(1, ids, 0);
    fbo = ids[0];
    external = texture(GL_TEXTURE_EXTERNAL_OES, 0, 0);
    decoder.start(external);
    grid = texture(GL_TEXTURE_2D, gw, gh);
    tmp = texture(GL_TEXTURE_2D, gw, gh);
    if ("singlePass".equals(reduction)) {
      reduce = program(true, REDUCE);
    } else {
      step = "stratified".equals(reduction) ? 4 : 2;
      small = texture(GL_TEXTURE_2D, (decoder.w + step - 1) / step, (decoder.h + step - 1) / step);
      down = program(true, step == 4 ? STRATIFIED : "void main(){color=video(uv);}");
      fold = program(false, (step == 4 ? "#define SPARSE\n" : "") + FOLD);
    }
    horizontal = program(false, FILTER);
    vertical = program(false, FILTER);
    if (!compact) {
      blur = texture(GL_TEXTURE_2D, gw, gh);
      finalDirect = program(panel, (panel ? "#define PANEL\n" : "") + FINISH);
    }
  }

  // Only reference trials allocate the staging texture and RGB blit shader.
  private void reference() {
    if (copy != 0)
      return;
    copy = texture(GL_TEXTURE_2D, decoder.w, decoder.h);
    convert = program(true, "void main(){color=video(uv);}");
    reduceRGB = program(false, REDUCE);
    if (panel)
      finalRGB = program(false, "#define PANEL\n" + FINISH);
  }

  private void pass(int p, int dest, int input, boolean staged) {
    glBindFramebuffer(GL_FRAMEBUFFER, dest == 0 ? 0 : fbo);
    if (dest != 0)
      glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, dest, 0);
    glViewport(0, 0,
        dest == 0          ? width
            : dest == copy ? decoder.w
                           : gw,
        dest == 0          ? height
            : dest == copy ? decoder.h
                           : gh);
    if (dest != 0 && dest == small)
      glViewport(0, 0, (decoder.w + step - 1) / step, (decoder.h + step - 1) / step);
    glUseProgram(p);
    glActiveTexture(GL_TEXTURE0);
    if (staged)
      glBindTexture(GL_TEXTURE_2D, copy);
    else {
      glBindTexture(GL_TEXTURE_EXTERNAL_OES, external);
      glUniformMatrix4fv(glGetUniformLocation(p, "transform"), 1, false, decoder.transform, 0);
    }
    glActiveTexture(GL_TEXTURE1);
    glBindTexture(GL_TEXTURE_2D, input);
    if (p == horizontal || p == vertical)
      glUniform2f(glGetUniformLocation(p, "axis"), p == horizontal ? 1f / gw : 0,
          p == vertical ? 1f / gh : 0);
    glDrawArrays(GL_TRIANGLES, 0, 3);
  }
  private long draw(boolean staged, boolean sync) {
    long start = System.nanoTime();
    if (staged)
      pass(convert, copy, 0, false);
    if (!staged && small != 0) {
      pass(down, small, 0, false);
      pass(fold, grid, small, false);
    } else
      pass(staged ? reduceRGB : reduce, grid, 0, staged);
    pass(horizontal, tmp, grid, false);
    pass(vertical, compact ? 0 : blur, tmp, false);
    if (!compact)
      pass(staged && panel ? finalRGB : finalDirect, 0, blur, staged);
    if (sync)
      glFinish();
    return (System.nanoTime() - start) / 1000;
  }

  private void read(ByteBuffer dst) {
    glReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE, dst);
  }
  private int[] difference() {
    int peak = 0, large = 0;
    long sum = 0, light = 0;
    int n = width * height;
    for (int i = 0; i < n; i++)
      for (int c = 0; c < 3; c++) {
        int x = a.get(i * 4 + c) & 255, y = b.get(i * 4 + c) & 255;
        int d = Math.abs(x - y);
        peak = Math.max(peak, d);
        sum += d;
        light += x;
        if (d > 4)
          large++;
      }
    return new int[] {peak, (int) sum, large, (int) light};
  }

  private boolean prepared;
  private long prepUs;
  private EGLSurface preparedOn;
  private Exception deferred;

  // Draw into the back buffer. The negotiated Flutter window stays unchanged
  // until a later next() swaps it. Keep one latched decoder frame in case the
  // engine replaces its surface between preparation and display.
  void prepareNext(Surface output) {
    if (prepared || deferred != null || output == null || !output.isValid())
      return;
    long start = System.nanoTime();
    try {
      init(output);
      if (!decoder.next())
        return;
      draw(false, true);
      int error = glGetError();
      if (error != GL_NO_ERROR)
        throw new IllegalStateException("GL error " + error);
      prepared = true;
      preparedOn = target;
      prepUs = (System.nanoTime() - start) / 1000;
    } catch (Exception e) {
      deferred = e;
    }
  }

  private void discardPrepared() {
    prepared = false;
    preparedOn = null;
    deferred = null;
  }

  Map<String, Object> next(Surface output, MethodCall request) throws Exception {
    long begin = System.nanoTime();
    init(output);
    boolean pair = Boolean.TRUE.equals(request.argument("pair"));
    boolean staged = Boolean.TRUE.equals(request.argument("staged"));
    boolean check = pair && Boolean.TRUE.equals(request.argument("check"));
    if (pair || staged)
      reference();
    long acquire = System.nanoTime();
    Number targetUs = request.argument("seekUs");
    if (targetUs != null) {
      discardPrepared();
      decoder.seek(targetUs.longValue());
    }
    if (deferred != null)
      throw deferred;
    if (prepared) {
      // A recreated surface has no back buffer contents. Redraw the same
      // latched frame, never advance the decoder to replace a lost buffer.
      if (preparedOn != target)
        draw(false, true);
      eglCheck(eglSwapBuffers(display, target));
      discardPrepared();
      Map<String, Object> result = new HashMap<>();
      result.put("pts", decoder.pts);
      result.put("prepUs", prepUs);
      return result;
    }
    boolean ahead = decoder.ready;
    if (!decoder.next())
      return null;
    Map<String, Object> row = new HashMap<>();
    long acquired = System.nanoTime();
    row.put("acquire", (acquired - acquire) / 1000);
    row.put("pts", decoder.pts);
    if (ahead)
      row.put("prepUs", decoder.queuedUs + decoder.signalUs);
    if (pair) {
      if (check && a == null) {
        a = ByteBuffer.allocateDirect(width * height * 4);
        b = ByteBuffer.allocateDirect(width * height * 4);
      }
      glFinish();
      for (int i = 0; i < 2; i++) {
        boolean rgb = i == 0 ? staged : !staged;
        row.put(rgb ? "copy" : "direct", draw(rgb, true));
        if (check)
          read(rgb ? b : a);
      }
      if (check)
        row.put("quality", difference());
    } else
      draw(staged, false);
    int error = glGetError();
    if (error != GL_NO_ERROR)
      throw new IllegalStateException("GL error " + error);
    long submitted = System.nanoTime();
    eglCheck(eglSwapBuffers(display, target));
    if (Boolean.TRUE.equals(request.argument("profile"))) {
      long swapped = System.nanoTime();
      if (Boolean.TRUE.equals(request.argument("sync")))
        glFinish();
      row.put("steps",
          new long[] {(acquire - begin) / 1000, decoder.queuedUs, decoder.signalUs, decoder.latchUs,
              (submitted - acquired) / 1000, (swapped - submitted) / 1000,
              (System.nanoTime() - swapped) / 1000, ahead ? 1 : 0});
    }
    return row;
  }
  void rewind(Surface surface) throws Exception {
    discardPrepared();
    if (decoder.ready)
      init(surface);
    decoder.rewind();
  }
  void detachSurface() {
    preparedOn = null;
    if (owner != null) {
      eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
      eglDestroySurface(display, target);
      owner = null;
    }
  }
  void close() {
    detachSurface();
    if (context != null)
      eglDestroyContext(display, context);
    if (display != null)
      eglTerminate(display);
  }
}
