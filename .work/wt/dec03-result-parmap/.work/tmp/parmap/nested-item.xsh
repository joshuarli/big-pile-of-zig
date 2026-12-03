let result = [1, 2] |> par-map(jobs: 2) { |value|
  {name: f"v{value}", xs: [value * 2, value + 1]}
}
assert result == [{name: "v1", xs: [2, 2]}, {name: "v2", xs: [4, 3]}]
