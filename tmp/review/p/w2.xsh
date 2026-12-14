error ItemError = Stop(item: Int)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item >= 2 { Err(ItemError.Stop(item)) } else { item }
}
proc go() -> Result[List[Int], ItemError] {
  let values = [1, 2, 3] |> par-map(jobs: 2) { |item| classify(item)? }
  Ok(values)
}
let r = go()
print ${r is Err(ItemError.Stop {item: 2})}
