import ij.Prefs;
import ij.process.ColorProcessor;
import ij.plugin.filter.GaussianBlur;
import java.io.*;
import java.nio.*;
// Synchronous local pipe. Times only the actual ImageJ call.
public class Live {
 public static void main(String[] argv) throws Exception {
    final int w=1152,h=800;
    Prefs.setThreads(1);
    DataInputStream in=new DataInputStream(new BufferedInputStream(System.in));
    DataOutputStream out=new DataOutputStream(new BufferedOutputStream(System.out));
    int[] pixels=new int[w*h];byte[] buf=new byte[pixels.length*4];
    IntBuffer values=ByteBuffer.wrap(buf).order(ByteOrder.LITTLE_ENDIAN).asIntBuffer();
    ColorProcessor image=new ColorProcessor(w,h,pixels);GaussianBlur blur=new GaussianBlur();
    for(int i=0;i<6;i++)blur.blurGaussian(image,48,48,0.002);
    try {
     while(true) {
        int s=in.readUnsignedByte();int mode=in.readUnsignedByte();
        in.readFully(buf);values.rewind();values.get(pixels);
        long t=System.nanoTime();blur.blurGaussian(image,s,s,mode==0?0.002:0.0002);t=System.nanoTime()-t;
        values.rewind();values.put(pixels);out.writeLong(t);out.write(buf);out.flush();
     }
    }catch(EOFException ok) {}
    System.exit(0);
 }
}
