error ItemError = Stop(item: Int)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item == 2 { Err(ItemError.Stop(item)) } else { item }
}
let outcome = try { [1, 2, 3] |> par-map(jobs: 1) { |item| classify(item)? } }
let values = outcome?
