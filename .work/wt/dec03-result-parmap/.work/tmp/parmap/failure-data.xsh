proc example(x: Int) [error] -> Result[Int, Str] {
  if x == 0 { return Err("bad") }
  Ok(x)
}
let values = [1, 0, 2] |> par-map(jobs: 2) { |x| example(x) }
assert values == [example(1), example(0), example(2)]
if let Err(problem) = values[1] {
  assert problem == "bad"
} else {
  assert false
}
print "kept failures as data"
