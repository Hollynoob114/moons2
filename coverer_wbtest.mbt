///|
/// Whitebox tests for `S2RegionCoverer` priority queue internals (`P2-2` / `T4`),
/// keeping `pkg.generated.mbti` 100% pure public S2 API.

///|
fn wb_sort_coverer_priorities(
  entries : Array[(Int32, Int32, Int32, S2CellId)],
  level_mod : Int32,
) -> Array[S2CellId] {
  let shift = 2 * level_mod
  let heap = CandidateHeap::new()
  for i = 0; i < entries.length(); i = i + 1 {
    let (lvl, n_children, n_terms, id) = entries[i]
    let prio = -((((lvl << shift) + n_children) << shift) + n_terms)
    let cand : CovererCandidate = {
      cell: S2Cell::from_id(id),
      is_terminal: false,
      children: [],
    }
    heap.push({ priority: prio, candidate: cand, })
  }
  let out : Array[S2CellId] = []
  while !heap.is_empty() {
    out.push(heap.pop().candidate.cell.id)
  }
  out
}

///|
test "Whitebox T4: CandidateHeap mixed-priority ordering and ascending S2CellId tie-break" {
  let f0_id = S2CellId::from_face(0)
  let id_c0 = f0_id.child(0)
  let id_c2 = f0_id.child(2)
  let id_c3 = f0_id.child(3)
  let c_b = f0_id.child(3).child(3)
  let popped = wb_sort_coverer_priorities(
    [
      (2, 2, 0, c_b), // deeper level -> lower priority
      (1, 2, 1, id_c3), // level 1, 2 children, 1 terminal
      (1, 2, 0, id_c2), // level 1, 2 children, 0 terminals (beats 1 terminal!)
      (1, 1, 0, id_c0), // level 1, 1 child (beats 2 children!)
      (1, 2, 0, id_c0), // tie with id_c2 -> smaller S2CellId pops first!
    ],
    1,
  )
  assert_eq(popped, [id_c0, id_c0, id_c2, id_c3, c_b])
}
