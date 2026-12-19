// Offline generator for polyline-reference.jsonl. Requires Google S2 Java 2.0.0.
// Write only reference inputs and results to stdout. No MoonS2 code is used.
import com.google.common.geometry.S2LatLng;
import com.google.common.geometry.S2Loop;
import com.google.common.geometry.S2Point;
import com.google.common.geometry.S2Polygon;
import com.google.common.geometry.S2Polyline;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Random;

public final class PolylineReference {
  private static S2Point point(double[] xy) {
    return S2LatLng.fromDegrees(xy[1], xy[0]).toPoint();
  }

  private static double[] pair(S2Point p) {
    S2LatLng ll = new S2LatLng(p);
    return new double[] {ll.lngDegrees(), ll.latDegrees()};
  }

  private static double[][] rectangle(double w, double e, double s, double n) {
    return new double[][] {{w,s}, {e,s}, {e,n}, {w,n}, {w,s}};
  }

  private static void emit(double[][] xy, double[] q, double fraction, double[][]... rings) {
    List<S2Point> vertices = new ArrayList<>();
    for (double[] p : xy) vertices.add(point(p));
    S2Polyline line = new S2Polyline(vertices);
    List<S2Loop> loops = new ArrayList<>();
    for (double[][] ring : rings) {
      List<S2Point> corners = new ArrayList<>();
      for (int i = 0; i < ring.length - 1; ++i) corners.add(point(ring[i]));
      S2Loop loop = new S2Loop(corners);
      loop.normalize();
      loops.add(loop);
    }
    S2Polygon polygon = new S2Polygon(loops);
    S2Point query = point(q);
    S2Point foot = line.project(query);
    int edge = line.getNearestEdgeIndex(query);
    double local = line.vertex(edge).angle(foot)
        / line.vertex(edge).angle(line.vertex(edge + 1));
    List<Object[]> clips = new ArrayList<>();
    for (S2Polyline part : polygon.intersectWithPolyline(line)) {
      double[][] coords = new double[part.numVertices()][];
      for (int j = 0; j < coords.length; ++j) coords[j] = pair(part.vertex(j));
      clips.add(new Object[] {coords, line.uninterpolate(part.vertex(0)),
          line.uninterpolate(part.vertex(coords.length - 1))});
    }
    Object[] input = {xy, q, fraction, rings};
    Object[] expected = {line.getArclengthAngle().radians(), pair(line.interpolate(fraction)),
        pair(foot), query.angle(foot), edge, local, line.uninterpolate(foot), clips.toArray()};
    System.out.print(Arrays.deepToString(new Object[] {input, expected}) + "\n");
  }

  public static void main(String[] args) {
    Random random = new Random(7291403L);
    double[][] shell = rectangle(-34, 34, -22, 22);
    double[][] hole = rectangle(-8, 8, -6, 6);
    for (int i = 0; i < 64; ++i) {
      double[][] xy = new double[5][2];
      for (int j = 0; j < xy.length; ++j) {
        xy[j][0] = -60 + 30 * j + random.nextInt(9);
        xy[j][1] = (random.nextInt(6001) - 3000) / 100.0;
      }
      double[] q = {random.nextInt(151) - 75, random.nextInt(91) - 45};
      emit(xy, q, random.nextDouble(), shell, hole);
    }
    for (int i = 0; i < 32; ++i) {
      double[][] xy = new double[4][2];
      for (double[] p : xy) {
        p[0] = random.nextInt(360) - 180;
        p[1] = random.nextInt(175) - 87;
      }
      double[] q = {random.nextInt(360) - 180, random.nextInt(175) - 87};
      emit(xy, q, random.nextDouble(), rectangle(160, -160, -60, 60));
    }
    for (int i = 0; i < 16; ++i) {
      double k = 0.125 + i * 0.5;
      emit(new double[][] {{161, k}, {178, -k}, {-161, k}}, new double[] {-179, 3}, 0.54,
          rectangle(170, -170, -12, 12), rectangle(177, -177, -4, 4));
      emit(new double[][] {{k, 65}, {-179 + k, 72}}, new double[] {90, 89}, 0.37,
          new double[][] {{-135, 77}, {-45, 77}, {45, 77}, {135, 77}, {-135, 77}});
    }
  }
}
