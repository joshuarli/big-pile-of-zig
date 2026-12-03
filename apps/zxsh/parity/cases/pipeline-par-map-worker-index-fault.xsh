let values = [1, 9] |> par-map(jobs: 2) { |x| [41, 42][x] }
print values[0]
