use nested.worker

let values = [1, 0] |> par-map(jobs: 2) { |x| worker.check(x) }
print values[0]
