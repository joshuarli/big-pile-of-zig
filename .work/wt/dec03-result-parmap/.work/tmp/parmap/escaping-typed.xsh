proc parse(x: Int) [error] -> Result[Int, Str] {
  if x == 0 { return Err("bad") }
  Ok(x)
}
proc apply() [error] -> Result[List[Int], Str] {
  Ok([1, 0] |> par-map(jobs: 2) { |x| parse(x)? })
}
assert apply() == Err("bad")
