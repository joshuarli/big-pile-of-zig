error LocalError = Failed(message: Str)
proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
proc string_failure() -> Result[Int, Str] { Err("bad") }
proc family_failure() -> Result[Int, LocalError] { Err(LocalError.Failed(message: "family")) }
proc assertion_failure() -> Result[Int, AssertionError] { Err(AssertionError.Failed(message: "assertion")) }
let result = retry [] { let _ = string_failure()?; assert true; assertion_failure() }
reveal_type(result)
