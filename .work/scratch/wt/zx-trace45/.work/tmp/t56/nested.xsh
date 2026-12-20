pure inc(n: Int) -> Int { n + 1 }
let values = [1, 2, 3] |> par-map(jobs: 3) { |index| inc(index) }
