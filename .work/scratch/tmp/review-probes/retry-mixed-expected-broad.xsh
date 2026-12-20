proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
proc string_failure() -> Result[Int, Str] { Err("bad") }
let result: Result[Unit, Error] = retry [] { let _ = untyped()?; let _ = string_failure()? }
