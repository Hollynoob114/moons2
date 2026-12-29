import com.google.common.geometry.S2EdgeUtil;
import com.google.common.geometry.S2LatLng;
import com.google.common.geometry.S2Point;
import java.io.BufferedWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.List;
import java.util.StringJoiner;

/** Exhaustive Google S2 Java 2.0.0 oracle. No spatial index or MoonS2 output. */
public final class CoastReference {
    private static final Path DATA = Paths.get("scripts/coast/data");
    private static final double TOLERANCE = 1e-12;
    private static final double RADIUS_RADIANS = 50000.0 / 6371010.0;

    private static final class Edge {
        final int line;
        final String id;
        final S2Point a;
        final S2Point b;

        Edge(int line, int segment, S2Point a, S2Point b) {
            this.line = line;
            this.id = line + ":" + segment;
            this.a = a;
            this.b = b;
        }
    }

    private static S2Point point(String[] fields) {
        return S2LatLng.fromDegrees(
                Double.parseDouble(fields[1]), Double.parseDouble(fields[2])).toPoint();
    }

    private static List<Edge> coastlines() throws Exception {
        List<Edge> edges = new ArrayList<>();
        int line = -1;
        int segment = 0;
        S2Point previous = null;
        for (String row : Files.readAllLines(DATA.resolve("shore.tsv"), StandardCharsets.UTF_8)) {
            String[] fields = row.split("\t");
            int id = Integer.parseInt(fields[0]);
            S2Point p = point(fields);
            if (id == line) {
                edges.add(new Edge(line, segment++, previous, p));
            } else {
                if (id != line + 1) throw new IllegalArgumentException("Unordered coastlines");
                line = id;
                segment = 0;
            }
            previous = p;
        }
        if (line != 133 || edges.size() != 4994) throw new IllegalStateException("Invalid coastline");
        return edges;
    }

    public static void main(String[] args) throws Exception {
        List<Edge> edges = coastlines();
        List<String> events = Files.readAllLines(DATA.resolve("events.tsv"), StandardCharsets.UTF_8);
        if (events.size() != 1507) throw new IllegalStateException("Invalid event count");
        double[] distances = new double[edges.size()];
        try (BufferedWriter out = Files.newBufferedWriter(Paths.get(args[0]), StandardCharsets.UTF_8);
             BufferedWriter nearby = args.length > 1
                     ? Files.newBufferedWriter(Paths.get(args[1]), StandardCharsets.UTF_8) : null) {
            for (String row : events) {
                String[] fields = row.split("\t");
                S2Point query = point(fields);
                double best = Double.POSITIVE_INFINITY;
                double second = Double.POSITIVE_INFINITY;
                StringJoiner within = new StringJoiner(",");
                int lastLine = -1;
                for (int i = 0; i < edges.size(); i++) {
                    Edge edge = edges.get(i);
                    double d = S2EdgeUtil.getDistance(query, edge.a, edge.b).radians();
                    distances[i] = d;
                    // Edges of a coastline are contiguous. Include each qualifying
                    // line once, even when some other line is closer.
                    if (d <= RADIUS_RADIANS && edge.line != lastLine) {
                        within.add(Integer.toString(edge.line));
                        lastLine = edge.line;
                    }
                    if (d < best) {
                        second = best;
                        best = d;
                    } else if (d < second) {
                        second = d;
                    }
                }
                // Adjacent edges can share the closest endpoint. Keep every valid ID.
                StringJoiner ids = new StringJoiner(",");
                for (int i = 0; i < edges.size(); i++) {
                    if (distances[i] - best <= TOLERANCE) ids.add(edges.get(i).id);
                }
                out.write(fields[0] + "\t" + best + "\t" + second + "\t" + ids + "\n");
                if (nearby != null && within.length() > 0) {
                    nearby.write(fields[0] + "\t" + within + "\n");
                }
            }
        }
    }
}
