pure choose(workers: Int) { [3] |> reduce-by(sum: true, jobs: workers) { |item| {key: "all", value: item} } }
let _ = choose(0)
