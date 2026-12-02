var pulls = 0
var closed = 0

stream values(first, second) {
  defer { closed += 1 }
  pulls += 1
  yield first
  pulls += 1
  yield second
}

pure total(source) { source |> sum() }
pure least(source) { source |> min() }
pure greatest(source) { source |> max() }

assert total([1, 2]) == 3
assert total(values(3, 5)) == 8
assert pulls == 2 and closed == 1
assert least(values(7, 2))? == 2
assert pulls == 4 and closed == 2
assert greatest(values("a", "z"))? == "z"
assert pulls == 6 and closed == 3
assert greatest([3, 1])? == 3
