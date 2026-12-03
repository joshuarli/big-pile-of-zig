pure compute(items: List[Int], jobs: Int) -> List[Int] {
  items |> par-map(jobs: jobs) { |x| 6 / x }
}
assert compute([], 2) == []
