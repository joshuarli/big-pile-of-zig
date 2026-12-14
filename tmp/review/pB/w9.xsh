error ItemError = Stop(item: Int)
error Other = Bad(code: Int)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item == 2 { Err(ItemError.Stop(item)) } else { item }
}
pure other(item: Int) -> Result[Int, Other] { if item == 3 { Err(Other.Bad(item)) } else { item } }
let outcome = try { let a = try { [1, 2, 3] |> par-map(jobs: 2) { |item| classify(item)? } }; [1, 2] |> par-map(jobs: 2) { |item| other(item)? } }
print ${outcome is Ok([1, 2])}
