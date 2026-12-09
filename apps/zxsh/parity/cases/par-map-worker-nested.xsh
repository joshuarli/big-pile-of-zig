error Bad = Zero(message: Str) : InvalidData
proc check(x: Int) [error] -> Result[Int, Bad] {
  return Err(Bad.Zero(message: "zero")) when x == 0
  Ok(x)
}
proc grid(rows: List[List[Int]]) [error] -> Result[List[List[Int]]] {
  rows |> par-map(jobs: 2) { |row| row |> par-map(jobs: 2) { |x| check(x)? } }
}
proc first_big(rows: List[List[Int]]) -> Int {
  let _ = rows |> par-map(jobs: 2) { |row| row |> par-map(jobs: 2) { |x|
    return x when x > 10
    x
  } }
  0
}
assert grid([[1, 2], [3, 4]])? == [[1, 2], [3, 4]]
if let Err(failure) = grid([[1, 2], [3, 0]]) { print f"nested {failure.message}" }
print $first_big([[1, 2], [3, 40]])
print $first_big([[1, 2], [3, 4]])
