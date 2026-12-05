var total = 0
proc add(item: Int) -> Int {
  total += item
  item
}
let _ = [1, 2] |> par-map(jobs: 1) { |item| add(item) }
