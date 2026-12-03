var captured = 0
let output = [1, 2] |> par-map(jobs: 2) { |x| captured += 1  # a comment
  x }
