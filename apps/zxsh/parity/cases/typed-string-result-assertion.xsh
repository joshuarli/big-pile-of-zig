let failed: Result[Int, Str] = Err("wrong")
let passed: Result[Int, Str] = Ok(7)
assert failed == passed
