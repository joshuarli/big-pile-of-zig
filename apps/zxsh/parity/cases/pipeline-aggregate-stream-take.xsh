var pulled = 0
var closed = 0

stream numbers(first, second) {
  defer { closed += 1 }
  pulled += 1
  yield first
  pulled += 1
  yield second
}

pure minimum(values) { values |> min() }

assert minimum(numbers(7, 2) |> take(1))? == 7
assert pulled == 1 and closed == 1
let limit = 0
let total = numbers(8, 2) |> take(limit) |> sum()
assert total == 0
assert pulled == 1 and closed == 1
let negative = -3
let empty = numbers(8, 2) |> take(negative) |> sum()
assert empty == 0
assert pulled == 1 and closed == 1
assert minimum(numbers(9, 3) |> take(5))? == 3
assert pulled == 3 and closed == 2
