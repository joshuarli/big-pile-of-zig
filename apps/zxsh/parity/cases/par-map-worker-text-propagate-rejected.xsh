proc text(x: Int) [error] -> Result[Int, Str] {
  return Err("text zero") when x == 0
  Ok(x)
}
proc unit_proc(xs: List[Int]) [error] {
  let v = xs |> par-map(jobs: 2) { |x| text(x)? }
  print f"unit {v.len()}"
}
test text_in_worker {
  let v = [1, 0] |> par-map(jobs: 2) { |x| text(x)? }
}
proc typed(xs: List[Int]) [error] -> Result[List[Int], Str] {
  Ok(xs |> par-map(jobs: 2) { |x| text(x)? })
}
assert typed([1, 0]) == Err("text zero")
