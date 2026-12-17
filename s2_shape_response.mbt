///|
/// The summary describes the bulk-built index. A particular query can still
/// scan all blocks (k >= edge_count), in which case no tree is replayed.
fn index_summary_json(index : S2ShapeIndex) -> Json {
  let mut splits = 0
  let mut peak = 0
  let mut count = 0
  let mut total = 0
  let mode = match index.nearest {
    None => {
      for shape in index.shapes {
        total += shape.num_edges()
      }
      "fixed"
    }
    Some(tree) => {
      total = tree.edge_count
      peak = tree.blocks.length() - tree.indexed
      for root in tree.roots {
        splits += root.splits
        peak = Int32::max(peak, root.peak)
        count += 2 * root.splits + 1
      }
      if count == 0 {
        "scan"
      } else {
        "tree"
      }
    }
  }
  {
    "mode": Json(mode),
    "splits": Json(splits),
    "max_leaf_blocks": Json(peak),
    "node_count": Json(count),
    "total_edges": Json(total),
  }
}

///|
fn closest_stats_json(stats : S2ClosestEdgeStats) -> Json {
  {
    "mode": Json(stats.mode),
    "splits": Json(stats.splits),
    "max_leaf_blocks": Json(stats.max_leaf_blocks),
    "nodes_visited": Json(stats.nodes_visited),
    "edges_tested": Json(stats.edges_tested),
    "subtrees_pruned": Json(stats.subtrees_pruned),
  }
}

///|
fn closest_items_json(results : Array[S2ClosestEdgeResult]) -> Json {
  let items : Array[Json] = []
  for item in results {
    let row : Map[String, Json] = Map([])
    row["shape_id"] = Json::number(item.shape_id().to_double())
    row["edge_id"] = Json::number(item.edge_id().to_double())
    row["distance_radians"] = Json::number(item.distance_radians())
    items.push(Json::object(row))
  }
  Json::array(items)
}

///|
/// Sibling extrema are often inherited from the parent. Reuse their exact
/// decimal text, keeping only the current descent's labels live.
priv struct CornerText {
  p : S2Point
  x : String
  y : String
  z : String
}

///|
fn corner_text(p : S2Point, parent : CornerText?) -> CornerText {
  {
    p,
    x: if parent is Some(a) && p.x == a.p.x {
      a.x
    } else {
      p.x.to_string()
    },
    y: if parent is Some(a) && p.y == a.p.y {
      a.y
    } else {
      p.y.to_string()
    },
    z: if parent is Some(a) && p.z == a.p.z {
      a.z
    } else {
      p.z.to_string()
    },
  }
}

///|
/// A binary tree on <=256 point blocks has at most 511 nodes. For larger
/// trees the recorded decisions determine exactly which branches to expand.
const FULL_TRACE_NODES : Int32 = 511

///|
priv struct ReplayNode {
  source : EdgeNode
  parent : Int32
  depth : Int32
  mut left : Int32
}

///|
/// The bridge builds one bulk root. Append each pair in left/right order
/// when its parent is entered. Every referenced child therefore already has
/// a stable ID, including a queue_child at the very end of the prefix.
/// At most 1 + 2*ceil(events/2) rows: each non-root enter consumes a queue.
fn replay_nodes(
  root : EdgeNode,
  events : Array[EdgeEvent],
) -> (Array[ReplayNode], Map[Int32, Int32]) {
  let rows : Array[ReplayNode] = [
    { source: root, parent: -1, depth: 0, left: -1, },
  ]
  let ids : Map[Int32, Int32] = { 0: 0 }
  for e in events {
    if e.kind != "enter_node" {
      continue
    }
    let parent = ids[e.node_id]
    let row = rows[parent]
    if row.source.children is Some((a, b)) {
      let left = rows.length()
      let depth = row.depth + 1
      row.left = left
      ids[e.node_id + 1] = left
      ids[e.node_id + 2 + 2 * a.splits] = left + 1
      rows.push({ source: a, parent, depth, left: -1, })
      rows.push({ source: b, parent, depth, left: -1, })
    }
  }
  (rows, ids)
}

///|
fn write_node_row(
  out : StringBuilder,
  node : EdgeNode,
  id : Int32,
  parent : Int32,
  depth : Int32,
  left : Int32,
  right : Int32,
  lo : CornerText,
  hi : CornerText,
) -> Unit {
  if id > 0 {
    out.write_char(',')
  }
  let leaf = node.children is None
  let folded = if !leaf && left == -1 { ",\"collapsed\":true" } else { "" }
  out.write_string(
    (
      $|{"node_id":\{id},"parent_id":\{parent},"depth":\{depth},"is_leaf":\{leaf}\{folded},"left_id":\{left},"right_id":\{right},"block_count":\{node.end - node.begin},"bbox_xyz":[\{lo.x},\{lo.y},\{lo.z},\{hi.x},\{hi.y},\{hi.z}]}
    ),
  )
}

///|
/// Small trees keep their complete, original preorder even at cap=1.
fn write_edge_node(
  out : StringBuilder,
  node : EdgeNode,
  id : Int32,
  parent : Int32,
  depth : Int32,
  parent_lo : CornerText?,
  parent_hi : CornerText?,
) -> Unit {
  let (left, right) = match node.children {
    None => (-1, -1)
    Some((a, _)) => (id + 1, id + 2 + 2 * a.splits)
  }
  let lo = corner_text(node.bounds.low, parent_lo)
  let hi = corner_text(node.bounds.high, parent_hi)
  write_node_row(out, node, id, parent, depth, left, right, lo, hi)
  if node.children is Some((a, b)) {
    write_edge_node(out, a, left, id, depth + 1, Some(lo), Some(hi))
    write_edge_node(out, b, right, id, depth + 1, Some(lo), Some(hi))
  }
}

///|
/// All strings interpolated here are internal labels or hex cell tokens.
/// Coordinates are validated unit vectors, bounds use finite padding and
/// 5.0 as the adaptive unbounded sentinel. Keep round-trip Double precision.
fn write_edge_events(
  out : StringBuilder,
  trace : EdgeTrace,
  ids : Map[Int32, Int32]?,
) -> Unit {
  for seq, e in trace.events {
    if seq > 0 {
      out.write_char(',')
    }
    let id = match ids {
      None => e.node_id
      Some(table) => table[e.node_id]
    }
    out.write_string(
      (
        $|{"seq":\{seq},"kind":"\{e.kind}","node_id":\{id},"lower_bound_chord2":\{e.lower},"best_chord2":\{e.bound}
      ),
    )
    if e.cell is Some(cell) {
      out.write_string(",\"cell_token\":\"\{cell.to_token()}\"")
    }
    if e.edges >= 0 {
      out.write_string(",\"edges_tested\":\{e.edges}")
    }
    if e.pruned > 0 {
      out.write_string(",\"pruned_count\":\{e.pruned}")
    }
    if e.best is Some((d, shape, edge)) {
      out.write_string(
        (
          $|,"best_shape_id":\{shape},"best_edge_id":\{edge},"best_distance_radians":\{d}
        ),
      )
    }
    out.write_char('}')
  }
}

///|
fn render_shape_response(
  index : S2ShapeIndex,
  answers : Array[ShapeAnswer],
  include_stats : Bool,
  trace : EdgeTrace?,
) -> String {
  if trace is Some(t) && answers[0] is Closest(hits, stats) {
    // The trace contract admits exactly one closest_edge. Avoid constructing
    // thousands of transient JSON maps for its fixed-schema nodes and events.
    let out = StringBuilder()
    out.write_string(
      (
        $|{"ok":true,"cell_level":\{index.cell_level},"shape_count":\{index.shape_count()}
      ),
    )
    if include_stats {
      out.write_string(",\"index_summary\":")
      out.write_string(index_summary_json(index).stringify())
    }
    out.write_string(",\"queries\":[{\"type\":\"closest_edge\",\"results\":")
    out.write_string(closest_items_json(hits).stringify())
    if include_stats {
      out.write_string(",\"stats\":")
      out.write_string(closest_stats_json(stats).stringify())
    }
    out.write_string(
      (
        $|,"trace":{"mode":"\{stats.mode}","truncated":\{t.truncated},"nodes":[
      ),
    )
    let mut ids = None
    if stats.mode == "tree" && index.nearest is Some(tree) {
      let root = tree.roots[0]
      let count = 2 * root.splits + 1
      let emitted = if count <= FULL_TRACE_NODES {
        write_edge_node(out, root, 0, -1, 0, None, None)
        count
      } else {
        let (rows, table) = replay_nodes(root, t.events)
        ids = Some(table)
        for i, row in rows {
          let box = row.source.bounds
          let right = if row.left < 0 { -1 } else { row.left + 1 }
          write_node_row(
            out,
            row.source,
            i,
            row.parent,
            row.depth,
            row.left,
            right,
            corner_text(box.low, None),
            corner_text(box.high, None),
          )
        }
        rows.length()
      }
      out.write_string(
        "],\"node_count\":\{count},\"nodes_complete\":\{emitted == count}",
      )
    } else {
      out.write_char(']')
    }
    out.write_string(",\"events\":[")
    write_edge_events(out, t, ids)
    out.write_string("]}}]}")
    return out.to_string()
  }
  let query_results : Array[Json] = []
  for answer in answers {
    match answer {
      Region(value) => query_results.push(value)
      Closest(hits, stats) => {
        let result : Map[String, Json] = Map([])
        result["type"] = Json::string("closest_edge")
        result["results"] = closest_items_json(hits)
        if include_stats {
          result["stats"] = closest_stats_json(stats)
        }
        query_results.push(Json::object(result))
      }
    }
  }
  let response : Map[String, Json] = Map([])
  response["ok"] = Json::boolean(true)
  response["cell_level"] = Json::number(index.cell_level.to_double())
  response["shape_count"] = Json::number(index.shape_count().to_double())
  if include_stats {
    response["index_summary"] = index_summary_json(index)
  }
  response["queries"] = Json::array(query_results)
  Json::object(response).stringify()
}
