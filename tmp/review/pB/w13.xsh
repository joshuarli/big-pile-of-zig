error ItemError = Stop(item: Int)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item == 2 { Err(ItemError.Stop(item)) } else { item }
}
proc work() [io, error] -> Result[Int, ItemError] {
  defer { print "outer cleanup" }
  let outcome = try {
    defer { print "inner cleanup" }
    [1, 2, 3] |> par-map(jobs: 2) { |item| classify(item)? }
  }
  print "after try"
  let values = outcome?
  values.len()
}
let r = work()
print ${r is Err(ItemError.Stop {item: 2})}
