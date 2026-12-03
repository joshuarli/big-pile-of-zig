pure collect(value) {
  var seen = []
  seen += [value]
  seen
}
assert collect("a") == ["a"]
assert collect(1) == [1]
