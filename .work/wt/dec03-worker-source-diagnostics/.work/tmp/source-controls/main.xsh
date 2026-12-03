let data = [0, 1] |> par-map(jobs: 2) { |x| 3 / x }
print data[0]
