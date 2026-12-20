proc string_failure() -> Result[Int, Str] { Err("bad") }
let result = retry [] { let _ = string_failure()?; string_failure() }
