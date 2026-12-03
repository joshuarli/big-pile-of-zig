let values = [1, 0, 2] |> par-map(jobs: 1) { |x| 6 / x }
print values[0]
