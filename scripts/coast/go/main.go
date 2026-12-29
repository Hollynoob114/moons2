// Go S2 nearest-edge baseline. Run from scripts/coast.
package main

import (
	"encoding/csv"
	"fmt"
	"os"
	"strconv"
	"time"

	"github.com/golang/geo/s2"
)

func records(path string) [][]string {
	f, err := os.Open(path)
	if err != nil {
		panic(err)
	}
	defer f.Close()
	reader := csv.NewReader(f)
	reader.Comma = '\t'
	rows, err := reader.ReadAll()
	if err != nil {
		panic(err)
	}
	return rows
}

func point(pair []string) s2.Point {
	lat, err := strconv.ParseFloat(pair[0], 64)
	if err != nil {
		panic(err)
	}
	lon, err := strconv.ParseFloat(pair[1], 64)
	if err != nil {
		panic(err)
	}
	return s2.PointFromLatLng(s2.LatLngFromDegrees(lat, lon))
}

func find(q *s2.EdgeQuery, target s2.Point) s2.EdgeQueryResult {
	hits := q.FindEdges(s2.NewMinDistanceToPointTarget(target))
	if len(hits) != 1 {
		panic("one closest edge required")
	}
	return hits[0]
}

func main() {
	lines := make([]s2.Polyline, 134)
	for _, row := range records("data/shore.tsv") {
		id, err := strconv.Atoi(row[0])
		if err != nil {
			panic(err)
		}
		lines[id] = append(lines[id], point(row[1:]))
	}
	rows := records("data/events.tsv")
	events := make([]s2.Point, len(rows))
	for i, row := range rows {
		events[i] = point(row[1:])
	}
	start := time.Now()
	index := s2.NewShapeIndex()
	for i := range lines {
		index.Add(&lines[i])
	}
	index.Build()
	query := s2.NewClosestEdgeQuery(index, s2.NewClosestEdgeQueryOptions().MaxResults(1))
	buildUS := time.Since(start).Seconds() * 1e6
	if len(os.Args) < 2 || os.Args[1] != "--bench" {
		for i, p := range events {
			hit := find(query, p)
			fmt.Printf("%s\t%d\t%d\t%v\n", rows[i][0], hit.ShapeID(), hit.EdgeID(), hit.Distance().Angle().Radians())
		}
		return
	}
	var checksum float64
	for _, p := range events {
		checksum += find(query, p).Distance().Angle().Radians()
	}
	start = time.Now()
	for j := 0; j < 30; j++ {
		for _, p := range events {
			checksum += find(query, p).Distance().Angle().Radians()
		}
	}
	elapsedUS := time.Since(start).Seconds() * 1e6
	fmt.Println(buildUS, elapsedUS, len(events)*30, checksum)
}
