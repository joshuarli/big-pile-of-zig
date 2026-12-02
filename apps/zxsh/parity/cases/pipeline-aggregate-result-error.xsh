pure total(values: Result[List[Int], Str]) -> Int { values |> sum() }
let values: Result[List[Int], Str] = Err("bad")
let _ = total(values)
