let rows = [{x: 1}, {y: 2}] |> par-map(jobs: 2) { |item| item.x }
print rows[0]
