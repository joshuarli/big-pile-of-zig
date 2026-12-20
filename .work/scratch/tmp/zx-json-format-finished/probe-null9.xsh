pure longest(roots: List[Str]) -> Str? {
  var selected = null
  for root in roots {
    if selected == null or root.count_chars() > selected.count_chars() { selected = root }
  }
  selected
}
assert longest(["a", "abc"]) == "abc"
