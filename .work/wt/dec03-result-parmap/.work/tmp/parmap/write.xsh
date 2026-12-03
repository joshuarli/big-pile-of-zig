var base = 2
let values = [1, 2, 3] |> par-map(jobs: 2) { |x| base += x; x }
print values[0]
