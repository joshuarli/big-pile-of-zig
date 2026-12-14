error ItemError = Stop(item: Int)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item >= 2 { Err(ItemError.Stop(item)) } else { item }
}
let outcome = try { [1, 2, 3] |> par-map(jobs: 2) { |item| classify(item)? } }
print ${outcome is Err(ItemError.Stop {item: 2})} ${outcome is Err(ItemError.Stop {item: 3})}
