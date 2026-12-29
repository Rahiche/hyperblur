package org.hyperblur.replay;

import android.app.Activity;
import android.graphics.*;
import android.hardware.HardwareBuffer;
import android.media.Image;
import android.media.ImageReader;
import android.os.Bundle;
import android.util.Log;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import org.json.JSONArray;
import org.json.JSONObject;

public final class Replay extends Activity {
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        new Thread(() -> {
            try {
                JSONArray rows = new JSONArray();
                for (int width : new int[]{1920,3840}) {
                    try (Target target = new Target(width)) {
                        target.measure(rows);
                    }
                }
                String report = rows.toString();
                if ("com.google.intent.action.TEST_LOOP".equals(getIntent().getAction())
                        && getIntent().getData() != null) {
                    try (OutputStream out = getContentResolver().openOutputStream(getIntent().getData(), "w")) {
                        out.write(report.getBytes(StandardCharsets.UTF_8));
                    }
                }
                for (int i=0; i<report.length(); i+=2400)
                    Log.i("HBReplay", (i/2400)+" "+report.substring(i,Math.min(i+2400,report.length())));
            } catch (Exception e) {
                Log.e("HBReplay","Replay failed",e);
            }
            runOnUiThread(this::finish);
        }).start();
    }

    final class Target implements AutoCloseable {
        final int w, h;
        final ImageReader reader;
        final HardwareRenderer renderer = new HardwareRenderer();
        final RenderNode root = new RenderNode("composite"), layer = new RenderNode("blur");
        final Paint maskPaint = new Paint();
        final ColorSpace srgb = ColorSpace.get(ColorSpace.Named.SRGB);
        long elapsed;

        Target(int width) {
            w=width;
            h=w*9/16;
            maskPaint.setBlendMode(BlendMode.DST_IN);
            reader = ImageReader.newInstance(w,h,PixelFormat.RGBA_8888,3,
                HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE | HardwareBuffer.USAGE_GPU_COLOR_OUTPUT);
            renderer.setSurface(reader.getSurface());
            renderer.setOpaque(true);
            root.setPosition(0,0,w,h);
            layer.setPosition(0,0,w,h);
            renderer.setContentRoot(root);
        }

        Bitmap load(String file) throws Exception {
            try (InputStream input=getAssets().open(w+"-"+file+".png")) {
                BitmapFactory.Options opt=new BitmapFactory.Options();
                opt.inScaled=false;
                opt.inPreferredConfig=Bitmap.Config.ARGB_8888;
                Bitmap image=BitmapFactory.decodeStream(input,null,opt);
                if (image==null || image.getWidth()!=w || image.getHeight()!=h)
                    throw new IllegalStateException("Incorrect fixture size");
                return image;
            }
        }

        Bitmap draw(Bitmap src, Bitmap mask, float radius) {
            long start=System.nanoTime();
            layer.setRenderEffect(RenderEffect.createBlurEffect(radius,radius,Shader.TileMode.CLAMP));
            layer.beginRecording().drawBitmap(src,0,0,null);
            layer.endRecording();
            RecordingCanvas canvas=root.beginRecording();
            canvas.drawBitmap(src,0,0,null);
            canvas.saveLayer(0,0,w,h,null);
            canvas.drawRenderNode(layer);
            canvas.drawBitmap(mask,0,0,maskPaint);
            canvas.restore();
            root.endRecording();
            int status=renderer.createRenderRequest().setWaitForPresent(true).syncAndDraw();
            try (Image image=reader.acquireNextImage()) {
                if (image==null) throw new IllegalStateException("Missing frame "+status);
                try (HardwareBuffer buf=image.getHardwareBuffer()) {
                    Bitmap gpu=Bitmap.wrapHardwareBuffer(buf,srgb);
                    Bitmap cpu=gpu.copy(Bitmap.Config.ARGB_8888,false);
                    elapsed=(System.nanoTime()-start)/1000;
                    gpu.recycle();
                    if (cpu.getWidth()!=w || cpu.getHeight()!=h)
                        throw new IllegalStateException("Invalid readback");
                    return cpu;
                }
            }
        }

        void measure(JSONArray rows) throws Exception {
            float radius=64;
            for (String scene : new String[]{"edge","orbit","tide","drift"}) {
                Bitmap src=load(scene), mask=load(scene+"-mask");
                JSONArray calibration=new JSONArray(), times=new JSONArray(), red=new JSONArray();
                if (scene.equals("edge")) {
                    float trial=64;
                    int best=512;
                    for (int i=0; i<4; i++) {
                        Bitmap image=draw(src,mask,trial);
                        int width=0;
                        for (int x=-256; x<=256; x++) {
                            int v=Color.red(image.getPixel(w/2+x,h/2));
                            if (v>=26 && v<=229) width++;
                        }
                        image.recycle();
                        if (width<2 || width>=510) throw new IllegalStateException("Edge calibration failed");
                        calibration.put(new JSONArray().put(trial).put(width));
                        if (Math.abs(width-162)<best) {
                            best=Math.abs(width-162);
                            radius=trial;
                        }
                        if (best<=4) break;
                        trial=Math.max(8,Math.min(192,trial*162/width));
                    }
                }
                for (int i=-2; i<10; i++) {
                    Bitmap image=draw(src,mask,radius);
                    if (i>=0) times.put(elapsed);
                    if (i==9) {
                        if (scene.equals("edge")) {
                            for (int x=-256; x<=256; x+=2)
                                red.put(Color.red(image.getPixel(w/2+x,h/2)));
                        } else {
                            for (int y=0; y<18; y++)
                                for (int x=0; x<32; x++)
                                    red.put(Color.red(image.getPixel((2*x+1)*w/64,(2*y+1)*h/36)));
                        }
                    }
                    image.recycle();
                }
                JSONObject row=new JSONObject().put("width",w).put("scene",scene)
                    .put("method","RenderEffect").put("radius",radius).put("us",times).put("red",red);
                if (scene.equals("edge")) row.put("calibration",calibration);
                rows.put(row);
                root.discardDisplayList();
                layer.discardDisplayList();
                src.recycle();
                mask.recycle();
            }
        }

        public void close() {
            renderer.destroy();
            reader.close();
        }
    }
}
