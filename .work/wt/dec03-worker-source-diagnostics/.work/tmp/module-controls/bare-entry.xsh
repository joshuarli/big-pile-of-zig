use helper

let values = [1, 0] |> par-map(jobs: 2) { |x| helper.check(x) }
print values[0]
