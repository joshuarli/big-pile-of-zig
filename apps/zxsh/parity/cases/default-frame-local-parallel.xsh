var seed = 5
pure choose(value = { let copy = seed; copy }) -> Int { value }
let values = [1, 2] |> par-map(jobs: 2) { |x| choose() + x }
assert values == [6, 7]
