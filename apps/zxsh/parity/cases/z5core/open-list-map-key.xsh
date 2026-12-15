type State = {changes: Map[Int, Int]}
pure chain(initial: State, start: Int) -> List[Int] {
  var state = initial
  var clusters = []
  var current = start
  while current < 5 {
    if current == 3 and ! clusters.is_empty() { state.changes[clusters[-1]] = 99 }
    clusters += [current]
    current += 1
  }
  let _ = state
  clusters
}
for c in chain({changes: {}}, 1) { print $c }
