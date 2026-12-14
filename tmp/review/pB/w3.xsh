error ItemError = Stop(item: Int)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item == 2 { Err(ItemError.Stop(item)) } else { item }
}
pure plain(item: Int) -> Result[Int] {
  if item == 3 { Err("plain three") } else { item }
}
let outcome = try { [1, 2, 3] |> par-map(jobs: 2) { |item| plain(classify(item)?)? } }
if let Err(e) = outcome { print $e.message } else { print "ok" }
