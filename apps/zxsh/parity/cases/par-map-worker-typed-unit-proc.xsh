error Bad = Zero(message: Str) : InvalidData
proc check(x: Int) [error] -> Result[Int, Bad] {
  return Err(Bad.Zero(message: "zero")) when x == 0
  Ok(x)
}
proc unit_proc(xs: List[Int]) [error] {
  let v = xs |> par-map(jobs: 2) { |x| check(x)? }
  print f"unit {v.len()}"
}
unit_proc([1, 2])
if let Err(failure) = unit_proc([3, 0]) {
  assert failure is Bad.Zero
  print f"failed {failure.message}"
}
unit_proc([0])
print "unreachable"
