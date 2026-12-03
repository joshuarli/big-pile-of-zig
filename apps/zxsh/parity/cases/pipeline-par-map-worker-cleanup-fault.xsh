proc leaf(x: Int) [error] -> Int {
  defer { assert x != 0 }
  6 / x
}
let values = [1, 0] |> par-map(jobs: 2) { |x| leaf(x) }
print values[0]
