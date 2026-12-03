let rows = ["normal", "\u{00}"] |> par-map(jobs: 2) { |input| Path(input) }
print rows[0]
