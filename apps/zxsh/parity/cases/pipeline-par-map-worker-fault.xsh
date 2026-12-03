pure work(x: Int) -> Int {
  var counter = 0
  while counter < x {
    counter += 1
  }
  3 / x
}
let values = [1000000000, 0] |> par-map(jobs: 2) { |x| work(x) }
print values[0]
