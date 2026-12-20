proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
proc string_failure() -> Result[Int, Str] { Err("bad") }
let result = retry [] { assert true; let _ = string_failure()?; untyped() }
reveal_type(result)
