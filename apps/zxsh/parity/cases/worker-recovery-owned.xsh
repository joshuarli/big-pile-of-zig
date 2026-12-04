error ItemError = Stop(message: Str)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item == 2 { Err(ItemError.Stop(f"value {item}")) } else { item }
}
for iteration in [1, 2, 3, 4, 5] {
  let outcome = try { [1, 2, 3] |> par-map(jobs: 2) { |item| classify(item)? } }
  assert outcome is Err(ItemError.Stop {message: "value 2"})
}
