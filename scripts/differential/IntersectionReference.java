// Offline oracle for intersection-reference.jsonl. Uses Google S2 Java 2.0.0 only.
import com.google.common.geometry.S2LatLng;
import com.google.common.geometry.S2Loop;
import com.google.common.geometry.S2Point;
import com.google.common.geometry.S2Polygon;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Random;

public final class IntersectionReference {
  private static final Random RNG = new Random(52193301L);

  private static S2Polygon polygon(double[][][] rings) {
    List<S2Loop> loops = new ArrayList<>();
    for (double[][] ring : rings) {
      List<S2Point> points = new ArrayList<>();
      for (int j = 0; j < ring.length - 1; ++j) {
        points.add(S2LatLng.fromDegrees(ring[j][1], ring[j][0]).toPoint());
      }
      S2Loop loop = new S2Loop(points);
      loop.normalize();
      if (!loop.isValid()) throw new IllegalArgumentException("invalid reference ring");
      loops.add(loop);
    }
    S2Polygon result = new S2Polygon(loops);
    if (!result.isValid()) throw new IllegalArgumentException("invalid reference polygon");
    return result;
  }

  // Direct spherical destination at a bearing, rounded to six decimal degrees.
  private static double[] destination(double x, double y, double r, double bearing) {
    double d = StrictMath.toRadians(r);
    double lat = StrictMath.toRadians(y);
    double target = StrictMath.asin(StrictMath.sin(lat) * StrictMath.cos(d)
        + StrictMath.cos(lat) * StrictMath.sin(d) * StrictMath.cos(bearing));
    double offset = StrictMath.atan2(StrictMath.sin(bearing) * StrictMath.sin(d) * StrictMath.cos(lat),
        StrictMath.cos(d) - StrictMath.sin(lat) * StrictMath.sin(target));
    double lng = ((x + StrictMath.toDegrees(offset) + 540) % 360) - 180;
    return new double[] {Math.round(lng * 1e6) / 1e6, Math.round(StrictMath.toDegrees(target) * 1e6) / 1e6};
  }

  private static double[][] ring(double x, double y, double radius, int count, boolean star) {
    double phase = RNG.nextDouble() * Math.PI;
    double[][] result = new double[count + 1][];
    for (int i = 0; i < count; ++i) {
      double r = radius * (star && i % 2 == 1 ? 0.42 : 1.0);
      result[i] = destination(x, y, r, phase - 2 * Math.PI * i / count);
    }
    result[count] = result[0];
    return result;
  }

  private static double[][] rect(double w, double e, double s, double n) {
    return new double[][] {{w,s},{e,s},{e,n},{w,n},{w,s}};
  }

  private static void emit(double[][][] a, double[][][] b) {
    S2Polygon left = polygon(a);
    S2Polygon right = polygon(b);
    S2Polygon result = new S2Polygon();
    result.initToIntersection(left, right);
    if (!result.isValid()) throw new IllegalStateException("invalid reference intersection");
    Object[] loops = new Object[result.numLoops()];
    for (int i = 0; i < loops.length; ++i) {
      S2Loop loop = result.loop(i);
      double[][] positions = new double[loop.numVertices()][];
      for (int j = 0; j < positions.length; ++j) {
        S2LatLng p = new S2LatLng(loop.orientedVertex(j));
        positions[j] = new double[] {p.lngDegrees(), p.latDegrees()};
      }
      loops[i] = new Object[] {loop.depth(), positions};
    }
    double[] areas = {left.getArea(), right.getArea(), result.getArea()};
    System.out.print(Arrays.deepToString(new Object[] {a, b, areas, loops}) + "\n");
  }

  public static void main(String[] args) {
    for (int i = 0; i < 144; ++i) {
      double x = (i % 6 == 0) ? 179.7 : RNG.nextDouble() * 360 - 180;
      double y = (i % 6 == 1) ? 87 : (i % 6 == 2) ? -87 : RNG.nextDouble() * 130 - 65;
      double r = 3 + RNG.nextDouble() * 19;
      double[] c = destination(x, y, r * (0.3 + (i % 9) * 0.25), RNG.nextDouble() * 2 * Math.PI);
      double[][] shell = ring(x, y, r, 10, i % 3 == 0);
      double[][][] a = i % 4 == 0 ? new double[][][] {shell, ring(x,y,0.21*r,5,false)}
          : new double[][][] {shell};
      double[][][] b = {ring(c[0], c[1], r * 1.15, 8, i % 2 == 0)};
      emit(a, b);
    }
    for (int i = 0; i < 16; ++i) {
      double x = -160 + 20 * i;
      double[][][] a = {rect(x-9,x+9,-11,11), rect(x-3,x+3,-5,5)};
      // One stripe produces two disconnected components. The second
      // intersection keeps an entire hole plus a new, separate hole.
      emit(a, new double[][][] {rect(x-7,x+7,-2,2)});
      emit(a, new double[][][] {rect(x-8,x+8,-8,8), rect(x+4,x+6,-1,1)});
    }
    emit(new double[][][] {rect(169,-169,-13,13), rect(178,-178,-3,3)},
        new double[][][] {rect(174,-174,-6,6)});
  }
}
