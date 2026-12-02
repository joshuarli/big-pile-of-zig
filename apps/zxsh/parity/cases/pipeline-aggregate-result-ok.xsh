pure total(values: Result[List[Int], Str]) -> Int { values |> sum() }
let values: Result[List[Int], Str] = Ok([2, 3])
assert total(values) == 5
pure generic_total(source) { source |> sum() }
assert generic_total(values) == 5
assert generic_total([7, 1]) == 8
