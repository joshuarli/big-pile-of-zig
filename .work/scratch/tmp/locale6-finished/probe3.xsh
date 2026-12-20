pure f(xs: List[Str]) -> Bool {
  for x in xs {
    var waiting = []
    for item in xs {
      if item == x {
        waiting = [@waiting, item]
      }
    }
    if waiting.is_empty() { return true }
  }
  false
}
assert ! f(["a"])
