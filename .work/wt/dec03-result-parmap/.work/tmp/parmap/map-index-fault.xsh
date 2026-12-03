let rows = ["one", "missing"] |> par-map(jobs: 2) { |x|
  let data = {one: 1}
  data[x]
}
print rows[0]
