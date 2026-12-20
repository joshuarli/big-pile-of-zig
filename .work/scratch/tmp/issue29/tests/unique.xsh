test distinct { |ctx|
  let parent = test.temp_path(ctx, name: "x")
  let paths = [1, 2] |> par-map(jobs: 2) { |_| test.temp_path(ctx, name: "x") }
  assert parent not in paths
}
