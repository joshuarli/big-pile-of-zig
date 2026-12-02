var closed = 0
stream values(first, second) {
  defer { closed += 1 }
  yield first
  yield second
}

stream literals() {
  yield 6
  yield 8
}

let sum = values(4, 6) |> sum()
let minimum = values(7, 2) |> min()?
let maximum = values("a", "z") |> max()?
assert sum == 10
assert minimum == 2
assert maximum == "z"
assert closed == 3
assert (literals() |> sum()) == 14
