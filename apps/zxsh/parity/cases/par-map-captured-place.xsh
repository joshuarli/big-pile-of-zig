var outer = {items: [0]}
proc write(item: Int) -> Int {
  outer.items[0] = item
  item
}
let _ = [1, 2] |> par-map(jobs: 2) { |item| write(item) }
