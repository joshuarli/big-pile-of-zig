proc parse(x: Int) [error] -> Result[Int, Str] {
  if x == 0 { return Err("bad") }
  Ok(x)
}
let results = [1, 0] |> par-map(jobs: 2) { |x|
  { if let Ok(value) = parse(x) { value } else { 0 } }
}
assert results == [1, 0]
