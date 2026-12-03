var base = 2
proc scale(x: Int) -> Int { base * x }
base = 3
let values = [1, 2, 3] |> par-map(jobs: 2) { |x| scale(x) }
print values[0]
