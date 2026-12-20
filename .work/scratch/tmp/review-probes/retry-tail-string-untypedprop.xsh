proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
proc string_failure() -> Result[Int, Str] { Err("bad") }
let result = retry [] { let _ = untyped()?; string_failure() }
