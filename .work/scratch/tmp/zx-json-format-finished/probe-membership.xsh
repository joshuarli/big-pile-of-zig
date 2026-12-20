pure names(n: Int) -> List[Str] {
  return ["item"] when n == 0
  var keys = []
  for name in names(n - 1) { if name not in keys { keys += [name] } }
  keys
}
assert names(1) == ["item"]
