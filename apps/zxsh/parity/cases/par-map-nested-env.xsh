proc write(item: Int) -> Int {
  e"XSH_PAR_MAP_VALUE" = "changed"
  item
}
let _ = [1] |> par-map(jobs: 1) { |outer|
  env ({XSH_PAR_MAP_VALUE: "private"}) {
    let rows = [outer] |> par-map(jobs: 1) { |item| write(item) }
    rows[0]
  }?
}
