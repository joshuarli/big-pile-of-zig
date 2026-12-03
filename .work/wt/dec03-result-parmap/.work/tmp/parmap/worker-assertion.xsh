let rows = [1, 0] |> par-map(jobs: 2) { |x|
  { assert x != 0; x }
}
print rows[0]
