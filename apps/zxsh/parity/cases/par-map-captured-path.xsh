proc write(item: Int) -> Int {
  env.PATH.append(p"/xsh-par-map")?
  item
}
let _ = [1, 2] |> par-map(jobs: 2) { |item| write(item) }
