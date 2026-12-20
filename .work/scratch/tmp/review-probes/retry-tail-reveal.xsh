proc string_failure() -> Result[Int, Str] { Err("bad") }
let result = retry [] { assert true; string_failure() }
reveal_type(result)
