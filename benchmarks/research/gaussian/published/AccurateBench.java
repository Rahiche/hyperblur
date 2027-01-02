import ij.Prefs;
import ij.plugin.filter.GaussianBlur;
import ij.process.ColorProcessor;
import java.nio.*;
import java.nio.file.*;
import java.util.*;

public class AccurateBench {
    public static void main(String[] args) throws Exception {
        Path d = Paths.get(args[0]);
        Prefs.setThreads(1);
        if (Prefs.getThreads() != 1 || Runtime.getRuntime().availableProcessors() != 1)
            throw new AssertionError();
        var accuracy = new Accurate_Gaussian_Blur();
        var standard = new GaussianBlur();
        String[] methods = {"builtIn", "accurate", "micro"};
        double[] eps = {.0002, .0002, 1e-6};
        Random rng = new Random(30219);
        int w = 3840, h = 2160;
        var names = Files.readAllLines(d.resolve("java.txt"));
        int[][] input = new int[names.size()][w * h];
        for (int k = 0; k < names.size(); k++)
            ByteBuffer.wrap(Files.readAllBytes(d.resolve(names.get(k) + ".in")))
                .order(ByteOrder.LITTLE_ENDIAN)
                .asIntBuffer()
                .get(input[k]);
        int[] pixels = new int[w * h];
        var proc = new ColorProcessor(w, h, pixels);
        var jobs = new ArrayList<Integer>();
        for (int j = 0; j < names.size() * methods.length; j++)
            jobs.add(j);
        System.out.println("scene,method,trial,ms,hash");
        for (int rep = -2; rep < 4; rep++) {
            Collections.shuffle(jobs, rng);
            for (int job : jobs) {
                int k = job / methods.length, m = job % methods.length;
                System.arraycopy(input[k], 0, pixels, 0, pixels.length);
                long before = System.nanoTime();
                if (m == 0)
                    standard.blurGaussian(proc, 64, 64, eps[m]);
                else
                    accuracy.blurGaussian(proc, 64, 64, eps[m]);
                long dt = System.nanoTime() - before;
                if (proc.getPixels() != pixels)
                    throw new AssertionError();
                int hash = Arrays.hashCode(pixels);
                if (rep >= 0)
                    System.out.println(names.get(k) + "," + methods[m] + "," + rep + "," +
                                       dt * 1e-6 + "," + hash);
                if (rep == 3) {
                    ByteBuffer buffer =
                        ByteBuffer.allocate(w * h * 4).order(ByteOrder.LITTLE_ENDIAN);
                    buffer.asIntBuffer().put(pixels);
                    Files.write(d.resolve(names.get(k) + "-" + methods[m] + ".out"),
                                buffer.array());
                }
            }
        }
    }
}
