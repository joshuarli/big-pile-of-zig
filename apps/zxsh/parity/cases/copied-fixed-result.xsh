pure replace(value, replacement) { var local = value; local = replacement; local }
let first: Result[Int, Str] = Err("first")
let second: Result[Int, Str] = Ok(17)
let result: Result[Int, Str] = replace(first, second)
assert result == second and first != result
assert replace(Ok(5), Ok(7)) == Ok(7)
