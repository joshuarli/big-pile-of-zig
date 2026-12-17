type State = {changes: Map[Int, Int]}

proc mark(flag: Bool) -> State {
  var state: State = {changes: {}}
  var clusters = []
  var i = 0
  while true {
    if flag and ! clusters.is_empty() { state.changes[clusters[-1]] = 9 }
    if i == 2 { break }
    clusters += [i]
    i += 1
  }
  state
}

proc running_total() -> Int {
  var xs = []
  var total = 0
  var i = 0
  while i < 3 {
    if i > 0 { total += xs[-1] + 1 }
    xs += [i]
    i += 1
  }
  total
}

proc main() {
  let a = [1] + []
  assert a == [1]
  let e = []
  let b = [1] + e
  assert b == [1]
  let f = []
  let c = f + [2]
  assert c == [2]
  let singleton = [6]
  let empty_ints = []
  assert singleton + empty_ints == singleton
  assert mark(true).changes[1] == 9
  assert mark(false).changes.len() == 0
  assert running_total() == 3
  print "ok"
}
