use nested.worker

let values = [1, 0] |> par-map(jobs: 2) { |x| 6 / worker.check(x + 1) - 1 / x }
print values[0]
