pure choose(value: Int, enabled: Bool, workers: Int) {
  [value] |> reduce-by(sum: enabled, jobs: workers) { |item| {key: "all", value: item} }
}
let _ = choose(7, false, 0)
