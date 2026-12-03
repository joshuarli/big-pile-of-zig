proc check(n: Int) [error] -> Result[Int] {
  assert n != 0
  n
}
let rows = [1, 0] |> par-map(jobs: 2) { |x| check(x) }
print rows[0]?
