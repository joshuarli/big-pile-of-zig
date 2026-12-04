error ItemError = Stop(message: Str)
pure classify(item: Int) -> Result[Int, ItemError] {
  if item == 2 { Err(ItemError.Stop("two")) } else { item }
}
pure ready() -> Result[Int] { 1 }
let outcome: Result[List[Int], Error] = try { let _ = ready()?; [1, 2, 3] |> par-map(jobs: 2) { |item| classify(item)? } }
if let Err(error) = outcome { assert error.message == "two" } else { assert false }
pure failure() -> Result[Int] { Err("before") }
let earlier: Result[List[Int], Error] = try { let _ = failure()?; [1, 2] |> par-map(jobs: 2) { |item| classify(item)? } }
if let Err(error) = earlier { assert error.message == "before" } else { assert false }
let success: Result[List[Int], Error] = try { [3, 4] |> par-map(jobs: 2) { |item| classify(item)? } }
if let Ok(values) = success { assert values == [3, 4] } else { assert false }
