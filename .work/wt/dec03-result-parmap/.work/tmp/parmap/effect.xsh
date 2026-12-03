proc emit(x: Int) [io] -> Int {
  print $x
  x
}
let values = [1, 2] |> par-map(jobs: 2) { |x| emit(x) }
print values[0]
