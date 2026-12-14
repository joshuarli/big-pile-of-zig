error ItemError = Stop(message: Str)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item == 2 { Err(ItemError.Stop("two")) } else { item }
}
let outcome = try { [1, 2, 3] |> par-map(jobs: 2) { |item| classify(item)? } }
let _ = outcome?
