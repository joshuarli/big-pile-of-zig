error WorkError = Rejected(code: Int, detail: Str) | Skipped(code: Int)
pure classify(item: Int) -> Result[Int, WorkError] {
  if item == 0 { Err(WorkError.Skipped(0)) } else if item == 1 { item } else { Err(WorkError.Rejected(item, "later")) }
}
for n in [0, 1, 2, 3] {
  let item = classify(n)
  print ${item is Err(WorkError.Rejected {code: 2, detail: "later"})}
}
