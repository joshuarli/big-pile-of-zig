error ItemError = Stop(item: Int)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item == 2 { Err(ItemError.Stop(item)) } else { item }
}
proc source() [io] -> List[Int] { print "source"; [1, 2, 3] }
proc witness() [io] {
  defer { print "closed" }
  let items = source()
  let outcome = try { items |> par-map(jobs: 2) { |item| classify(item)? } }
  print ${outcome is Err(ItemError.Stop {item: 2})}
}
witness()
let okay = try { [3, 4] |> par-map(jobs: 3) { |item| classify(item)? } }
if let Ok(values) = okay { assert values == [3, 4] } else { assert false }
let no_items: List[Int] = []
let empty = try { no_items |> par-map(jobs: 2) { |item| classify(item)? } }
if let Ok(values) = empty { assert values == [] } else { assert false }
