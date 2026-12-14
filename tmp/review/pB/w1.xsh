error ItemError = Stop(item: Int)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item >= 2 { Err(ItemError.Stop(item)) } else { item }
}
let outcome = try { [1, 2, 3, 4, 5, 6] |> par-map(jobs: 3) { |item| classify(item)? } }
match outcome {
  Ok(values) => print "ok"
  Err(ItemError.Stop {item}) => print "stop $item"
}
