///|
/// Strict dominance at both ends proves the whole minor arc lies on one
/// face: every point is a positive linear combination of the endpoints.
/// Leave a wider margin than the padded UV clipper, including roundoff.
fn line_interior_face(p : S2Point) -> Int32 {
  let x = p.x.abs()
  let y = p.y.abs()
  let z = p.z.abs()
  let gap = 2.0 * CELL_UV_PADDING
  if x > Double::max(y, z) + gap {
    if p.x > 0 {
      0
    } else {
      3
    }
  } else if y > Double::max(x, z) + gap {
    if p.y > 0 {
      1
    } else {
      4
    }
  } else if z > Double::max(x, y) + gap {
    if p.z > 0 {
      2
    } else {
      5
    }
  } else {
    -1
  }
}

///|
/// Return the union of closed face contacts. Nearly antipodal edges use
/// the general coverer's spherical distance fallback at every level.
fn line_face_mask(points : Array[S2Point]) -> Int32 {
  let mut mask = 0
  let mut prev = line_interior_face(points[0])
  for i in 1..<points.length() {
    let next = line_interior_face(points[i])
    if prev == next && next >= 0 {
      mask = mask | (1 << next)
    } else {
      let a = points[i - 1]
      let b = points[i]
      if a.dot(b) < -0.999999 {
        return 0
      }
      for face in 0..<NUM_FACES {
        if (mask & (1 << face)) == 0 &&
          edge_intersects_padded_cell(a, b, S2Cell::from_face(face)) {
          mask = mask | (1 << face)
        }
      }
    }
    prev = next
  }
  mask
}

///|
#valtype
priv struct LineCell {
  id : S2CellId
  i : Int32
  j : Int32
  orientation : Int32
  begin : Int32
  end : Int32
}

///|
#valtype
priv struct FaceArc {
  a : S2Point
  b : S2Point
  range : ArcRange
}

///|
/// Cells at one depth in Hilbert order. Each cell owns one contiguous
/// slice of projected arcs, even if a line leaves and re-enters it.
priv struct LineLevel {
  cells : Array[LineCell]
  arcs : Array[FaceArc]
}

///|
fn LineLevel::new(vertices : Int32, reserve : Int32) -> LineLevel {
  {
    cells: Array(capacity=2 * reserve),
    arcs: Array(capacity=vertices + 2 * reserve),
  }
}

///|
fn LineLevel::seed(
  self : LineLevel,
  points : Array[S2Point],
  mask : Int32,
) -> Bool {
  let arcs = self.arcs
  for face in 0..<NUM_FACES {
    if (mask & (1 << face)) == 0 {
      continue
    }
    let begin = arcs.length()
    let mut a = face_xyz_to_uvw(face, points[0])
    for i in 1..<points.length() {
      let b = face_xyz_to_uvw(face, points[i])
      if mask == 1 << face {
        arcs.push({ a, b, range: { lo: 0.0, hi: 1.0, }, })
      } else {
        let range = clip_face_rect(a, b, -1.0, 1.0, -1.0, 1.0)
        if range.visible(a.z, b.z) {
          arcs.push({ a, b, range, })
        }
      }
      a = b
    }
    if arcs.length() > DEFAULT_COVERER_MAX_WORK || arcs.length() == begin {
      return false
    }
    self.cells.push({
      id: S2CellId::from_face(face),
      i: 0,
      j: 0,
      orientation: face & SWAP_MASK,
      begin,
      end: arcs.length(),
    })
  }
  true
}

///|
fn LineCell::split(
  self : LineCell,
  level : Int32,
  arcs : Array[FaceArc],
  next : LineLevel,
  max_children : Int32,
  terminal : Bool,
) -> Unit {
  // The parent has already clipped the four outer planes. Test only
  // the two new half-spaces for each child, using the same UV padding.
  let children = next.cells
  let clipped = next.arcs
  let first_child = children.length()
  let size = S2CellId::size_ij_for_level(level)
  let order = k_pos_to_ij[self.orientation]
  let pad = CELL_UV_PADDING
  let u = st_to_uv(ij_to_st_min(self.i + size))
  let v = st_to_uv(ij_to_st_min(self.j + size))
  for pos in 0..<4 {
    let ij = order[pos]
    let east = ij >> 1 != 0
    let north = (ij & 1) != 0
    let u_split = if east { u - pad } else { u + pad }
    let v_split = if north { v - pad } else { v + pad }
    let begin = clipped.length()
    for k in self.begin..<self.end {
      let arc = arcs[k]
      let a = arc.a
      let b = arc.b
      let horizontal = if east {
        arc.range.clip(a.x - u_split * a.z, b.x - u_split * b.z)
      } else {
        arc.range.clip(u_split * a.z - a.x, u_split * b.z - b.x)
      }
      if !horizontal.overlaps() {
        continue
      }
      let range = if north {
        horizontal.clip(a.y - v_split * a.z, b.y - v_split * b.z)
      } else {
        horizontal.clip(v_split * a.z - a.y, v_split * b.z - b.y)
      }
      if range.visible(a.z, b.z) {
        clipped.push({ a, b, range, })
        if terminal || children.length() - first_child >= max_children {
          break
        }
      }
    }
    if clipped.length() > begin {
      children.push({
        id: self.id.child(pos),
        i: self.i + (ij >> 1) * size,
        j: self.j + (ij & 1) * size,
        orientation: self.orientation ^ k_pos_to_orientation[pos],
        begin,
        end: clipped.length(),
      })
      if children.length() - first_child > max_children {
        break
      }
    }
  }
}

///|
fn select_line_children(
  parents : Array[LineCell],
  children : Array[LineCell],
  ends : Array[Int32],
  counts : FixedArray[Int32],
  available : Int32,
  terminal : Bool,
  result : Array[S2CellId],
) -> Unit {
  // All children are terminal only at max_level. Thus the generic heap
  // orders this level by child count, then by increasing Hilbert id.
  // One-child refinements cost no extra cells. Each n-child refinement
  // after that costs n-1. A full set of four leaves collapses immediately.
  let mut extra = Int32::max(0, available)
  for n in 2..<5 {
    counts[n] = Int32::min(counts[n], extra / (n - 1))
    extra -= counts[n] * (n - 1)
  }
  let mut start = 0
  let mut keep = 0
  for i in 0..<parents.length() {
    let n = ends[i] - start
    if counts[n] > 0 && !(terminal && n == 4) {
      counts[n] -= 1
      for k in start..<ends[i] {
        if terminal {
          result.push(children[k].id)
        } else {
          children[keep] = children[k]
          keep += 1
        }
      }
    } else {
      result.push(parents[i].id)
    }
    start = ends[i]
  }
  // Accepted children stay in Hilbert order and become the next level.
  children.truncate(keep)
}

///|
/// S2RegionCoverer specialized for exterior line covers at min_level=0,
/// level_mod=1. Only visit arcs that touched the parent, reusing two levels
/// of storage. Return None for the general checked path if either its
/// candidate budget or our independent temporary fragment limit is reached.
fn index_line_cover(
  points : Array[S2Point],
  max_level : Int32,
  max_cells : Int32,
) -> Array[S2CellId]? {
  if points.length() < 2 ||
    (max_level > 0 && points.length() > DEFAULT_COVERER_MAX_WORK) {
    return None
  }
  let mask = line_face_mask(points)
  if mask == 0 {
    return None
  }
  // Bound the initial allocation independently of the requested budget.
  let reserve = if max_level == 0 {
    NUM_FACES
  } else {
    Int32::min(64, max_cells)
  }
  let result : Array[S2CellId] = Array(capacity=reserve)
  if max_level == 0 {
    for face in 0..<NUM_FACES {
      if (mask & (1 << face)) != 0 {
        result.push(S2CellId::from_face(face))
      }
    }
    return Some(result)
  }
  let mut frontier = LineLevel::new(points.length(), reserve)
  if !frontier.seed(points, mask) {
    return None
  }
  // Charge every child of every active parent even if its split is
  // rejected early. The checked coverer handles any exhausted fast path.
  let mut work = NUM_FACES
  let mut next = LineLevel::new(points.length(), reserve)
  let ends : Array[Int32] = Array(capacity=reserve)
  let counts = FixedArray::make(5, 0)
  for level = 1
      level <= max_level && !frontier.cells.is_empty()
      level = level + 1 {
    work += 4 * frontier.cells.length()
    if work > DEFAULT_COVERER_MAX_WORK {
      return None
    }
    next.cells.clear()
    next.arcs.clear()
    ends.clear()
    for k in 0..<5 {
      counts[k] = 0
    }
    let available = max_cells - result.length() - frontier.cells.length()
    for cell in frontier.cells {
      let begin = next.cells.length()
      // Each earlier two-child split consumes one slot before any
      // more expensive split. One hit past this bound forces the parent.
      let max_children = Int32::max(1, available - counts[2] + 1)
      cell.split(level, frontier.arcs, next, max_children, level == max_level)
      let n = next.cells.length() - begin
      if n == 0 || next.arcs.length() > DEFAULT_COVERER_MAX_WORK {
        return None
      }
      counts[n] += 1
      ends.push(next.cells.length())
    }
    select_line_children(
      frontier.cells,
      next.cells,
      ends,
      counts,
      available,
      level == max_level,
      result,
    )
    if result.length() + next.cells.length() > DEFAULT_COVERER_MAX_OUTPUT_CELLS {
      return None
    }
    let previous = frontier
    frontier = next
    next = previous
  }
  let union : S2CellUnion = { cells: result, }
  Some(union.normalize().cells)
}
