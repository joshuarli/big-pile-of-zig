pure classify(item: Int) -> Result[Int] {
  if item >= 2 { Err(f"stop {item}") } else { item }
}
proc go() -> Result[List[Int]] {
  [1, 2, 3, 4, 5, 6] |> par-map(jobs: 3) { |item| classify(item)? }
}
if let Err(e) = go() { print $e.message } else { print "ok" }
