var total = 0
proc write() { total = 1 }
proc writer() -> Proc { return write }
let erased = writer()
let _ = [1, 2] |> par-map(jobs: 2) { |item| let _ = erased.call()?; item }
  |> reduce-by(sum: true) { |n| {key: "all", value: n} }
