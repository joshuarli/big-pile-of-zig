var multiplier = 2
proc scale(x: Int) -> Int { multiplier * x }
multiplier = 3
let scaled = [4, 2, 8, 0, 6] |> par-map(jobs: 2) { |x| scale(x) }
assert scaled == [12, 6, 24, 0, 18]
assert multiplier == 3

pure offset(items: List[Int], jobs: Int, base: Int) -> List[Int] {
  items |> par-map(jobs: jobs) { |x|
    var y = x + base
    y += 1
    y
  }
}
assert offset([4, 2, 8, 0, 6], 3, 10) == [15, 13, 19, 11, 17]
assert offset([], 2, 10) == []
assert offset([2], 20, 0) == [3]

proc leaf(value: Int) [error] -> Result[List[Int]] { [value] }
proc middle(value: Int) [error] -> Result[List[Int]] { leaf(value)? }
let nested = [1, 2] |> par-map(jobs: 2) { |x| middle(x) }
assert nested == [Ok([1]), Ok([2])]

proc example(x: Int) [error] -> Result[Int, Str] {
  if x == 0 { return Err("bad") }
  Ok(x)
}
let complete = [1, 0, 2] |> par-map(jobs: 2) { |x| example(x) }
assert complete == [example(1), example(0), example(2)]
if let Err(problem) = complete[1] {
  assert problem == "bad"
} else {
  assert false
}
