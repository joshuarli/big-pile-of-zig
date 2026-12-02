pure repeated(value: Int, jobs: Int) { [value, value] |> par-map(jobs: jobs) { |item| item } }
let _ = repeated(7, 0)
