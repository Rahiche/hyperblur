import ij.Prefs;
import ij.process.ColorProcessor;
import ij.plugin.filter.GaussianBlur;

public class Trial {
    final GaussianBlur base = new GaussianBlur();
    final Accurate_Gaussian_Blur schmid = new Accurate_Gaussian_Blur();
    final ColorProcessor proc;
    final int[] active;
    public Trial(int w,int h) {
        Prefs.setThreads(1);
        if (Prefs.getThreads()!=1 || Runtime.getRuntime().availableProcessors()!=1)
            throw new IllegalStateException("one worker required");
        active=new int[w*h];proc=new ColorProcessor(w,h,active);
    }
    public long run(int[] data, double sigma, int method) {
        System.arraycopy(data,0,active,0,data.length);
        long t=System.nanoTime();
        if (method==2) schmid.blurGaussian(proc,sigma,sigma,0.000001);
        else base.blurGaussian(proc,sigma,sigma,method==0?0.002:0.0002);
        return System.nanoTime()-t;
    }
    public int[] output(){return active;}
}
