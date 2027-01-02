import ij.Prefs;
import ij.plugin.filter.GaussianBlur;
import ij.process.ColorProcessor;

// ColorProcessor's packed RGB int[] has BGRA byte order on little-endian x86.
// Restore the original pixels before the clock starts. Time ImageJ's actual
// color conversion, three float blurs and byte packing, including any GC.
public final class PhotoBlur {
    private final GaussianBlur blur = new GaussianBlur();
    private final ColorProcessor image;
    private final int[] data;

    public PhotoBlur(int w, int h) {
        Prefs.setThreads(1);
        if (Prefs.getThreads() != 1 || Runtime.getRuntime().availableProcessors() != 1)
            throw new IllegalStateException("Expected one processor");
        data = new int[w * h];
        image = new ColorProcessor(w, h, data);
    }

    public long run(int[] pixels, double sigma, double accuracy) {
        System.arraycopy(pixels, 0, data, 0, data.length);
        long start = System.nanoTime();
        blur.blurGaussian(image, sigma, sigma, accuracy);
        long elapsed = System.nanoTime() - start;
        if (image.getPixels() != data) throw new IllegalStateException("Unexpected output");
        return elapsed;
    }

    public int[] result() { return data; }
}
