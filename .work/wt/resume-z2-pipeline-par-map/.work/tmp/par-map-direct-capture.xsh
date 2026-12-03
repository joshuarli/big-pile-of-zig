var captured = 0
let rows = [1, 2] |> par-map(jobs: 1) { |item| captured += 1; item }
assert captured == 2
