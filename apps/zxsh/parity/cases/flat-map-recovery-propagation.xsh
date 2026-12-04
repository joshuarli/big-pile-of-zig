error ExpansionError = Stop(item: Int)
pure expand(item: Int) -> Result[List[Int], ExpansionError] {
  if item == 2 { Err(ExpansionError.Stop(item)) } else { [item] }
}
let outcome = try { [1, 2, 3] |> flat-map { |item| expand(item)? } }
print ${outcome is Err(ExpansionError.Stop {item: 2})}
