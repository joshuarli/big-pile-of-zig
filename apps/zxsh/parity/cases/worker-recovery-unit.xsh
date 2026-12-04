error ItemError = Stop(item: Int)
pure check(item: Int) -> Result[Unit, ItemError] {
  if item == 2 { Err(ItemError.Stop(item)) } else { Ok() }
}
let outcome = try { [1, 2, 3] |> par-map(jobs: 2) { |item| check(item)?; item } }
print ${outcome is Err(ItemError.Stop {item: 2})}
