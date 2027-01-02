import java.io.*;
import java.nio.*;
import java.nio.file.*;
import java.util.*;

public final class IJBench {
  public static void main(String[] args) throws Exception {
    Path dir = Paths.get(args[0]);
    Random rng = new Random(764348);
    System.out.println("name,width,height,sigma,method,trial,ms,hash");
    for (String line : Files.readAllLines(dir.resolve("sizes.txt"))) {
      String[] tokens = line.split(" ");
      String name = tokens[0];
      int w = Integer.parseInt(tokens[1]), h = Integer.parseInt(tokens[2]);
      PhotoBlur test = new PhotoBlur(w, h);
      // BGRA on little-endian. No PNG loader or color profile conversion in Java.
      ByteBuffer buf = ByteBuffer.wrap(Files.readAllBytes(dir.resolve(name + ".bin")))
                           .order(ByteOrder.LITTLE_ENDIAN);
      int[] source = new int[w * h];
      buf.asIntBuffer().get(source);
      if (name.equals("kodim01"))
        for (int j = 0; j < 18; j++) test.run(source, 64, j % 2 == 0 ? .0002 : .002);
      ArrayList<Integer> methods = new ArrayList<>();
      for (int s : new int[] {16, 32, 48, 64, 96})
        for (int t = 0; t < 2; t++) methods.add(2 * s + t);
      for (int trial = -1; trial < 5; trial++) {
        Collections.shuffle(methods, rng);
        for (int id : methods) {
          int s = id / 2;
          String method = id % 2 == 0 ? "imagej" : "tight";
          long dt = test.run(source, s, id % 2 == 0 ? .002 : .0002);
          int hash = Arrays.hashCode(test.result());
          if (trial >= 0)
            System.out.println(name + "," + w + "," + h + "," + s + "," + method + "," + trial + ","
                + (dt / 1e6) + "," + hash);
          if (trial == 4) {
            buf.asIntBuffer().put(test.result());
            Files.write(dir.resolve(name + "-" + s + "-" + method + ".bin"), buf.array());
          }
        }
      }
    }
  }
}
