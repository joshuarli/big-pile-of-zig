let rows = [0, 4] |> par-map(jobs: 2) { |pos| "x".byte_at(pos) }
print rows[0]
