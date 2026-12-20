error LocalError = Failed(message: Str)
proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
proc family_failure() -> Result[Int, LocalError] { Err(LocalError.Failed(message: "family")) }
let result = retry [] { let _ = family_failure()?; untyped() }
match result { Ok(_) => print "ok"; Err(_) => print "err" }
