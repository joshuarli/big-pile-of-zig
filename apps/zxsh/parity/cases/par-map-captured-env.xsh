proc write(item: Int) -> Int {
  e"XSH_PAR_MAP_VALUE" = "changed"
  item
}
let _ = [1] |> par-map(jobs: 2) { |item| write(item) }
