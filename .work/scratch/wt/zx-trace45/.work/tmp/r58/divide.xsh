let _ = [0, 0] |> par-map(jobs: 2) { |n| 1 / n }
