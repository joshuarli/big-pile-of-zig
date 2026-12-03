pure rows(jobs: Int) { [1, 2] |> par-map(jobs: jobs) { |x| x * 2 } }
let output = rows(0)
print output[0]
