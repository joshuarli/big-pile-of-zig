error ItemError = Stop(message: Str)
pure classify(item: Int) -> Result[Int, ItemError] { Err(ItemError.Stop("boom")) }
let outcome = try { [1, 2] |> par-map(jobs: 2) { |item| classify(item)? } }
let value = outcome?
