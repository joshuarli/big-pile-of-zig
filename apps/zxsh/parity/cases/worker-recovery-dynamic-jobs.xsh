error ItemError = Stop(item: Int)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item == 2 { Err(ItemError.Stop(item)) } else { item }
}
for jobs in [1, 2, 4] {
  let outcome = try { [1, 2, 3] |> par-map(jobs: jobs) { |item| classify(item)? } }
  assert outcome is Err(ItemError.Stop {item: 2})
}
