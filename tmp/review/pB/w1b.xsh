error ItemError = Stop(item: Int)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item >= 2 { Err(ItemError.Stop(item)) } else { item }
}
let outcome = try { [1, 2, 3] |> par-map(jobs: 2) { |item| classify(item)? } }
if let Err(e) = outcome { print $e.message } else { print "ok" }
match outcome {
  Ok(values) => print "ok"
  Err(ItemError.Stop {item}) => print "stop $item"
}
