pure invert(x: Int) -> Int { 6 / x }
pure compute(items: List[Int]) -> List[Int] {
  items |> par-map(jobs: 2) { |x| invert(x) }
}
let rows = compute([0, 1])
print rows[0]
