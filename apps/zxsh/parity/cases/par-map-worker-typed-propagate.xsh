error Bad = Zero(message: Str) : InvalidData
proc check(x: Int) [error] -> Result[Int, Bad] {
  return Err(Bad.Zero(message: "zero")) when x == 0
  Ok(x)
}
proc all(xs: List[Int]) [error] -> Result[List[Int], Bad] {
  Ok(xs |> par-map(jobs: 2) { |x| check(x)? })
}
proc untyped(xs: List[Int]) [error] -> Result[List[Int]] {
  xs |> par-map(jobs: 2) { |x| check(x)? }
}
assert all([1, 2])? == [1, 2]
if let Err(e) = all([1, 0, 3]) { print f"typed {e.message}" }
assert untyped([4, 5])? == [4, 5]
if let Err(e) = untyped([0]) { print f"untyped {e.message}" }
let v = [7, 8] |> par-map(jobs: 2) { |x| check(x)? }
print $v.len()
let w = [7, 0] |> par-map(jobs: 2) { |x| check(x)? }
print "unreachable"
