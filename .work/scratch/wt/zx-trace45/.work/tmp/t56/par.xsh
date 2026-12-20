let xs = ["only"]
let values = [1, 2, 3] |> par-map(jobs: 1) { |index| xs[index] }
