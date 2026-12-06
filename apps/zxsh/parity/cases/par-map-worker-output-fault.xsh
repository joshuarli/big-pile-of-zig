let ys = [0, 5] |> par-map(jobs: 2) { |n|
  print f"item {n}"
  [1][n]
}
