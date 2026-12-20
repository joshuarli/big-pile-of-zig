error LocalError = Failed(message: Str)
proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
proc family_failure() -> Result[Int, LocalError] { Err(LocalError.Failed(message: "family")) }
proc string_failure() -> Result[Int, Str] { Err("bad") }
let result = retry [] { let _ = family_failure()?; let _ = string_failure()?; untyped() }
reveal_type(result)
