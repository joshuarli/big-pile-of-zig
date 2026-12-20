error LocalError = Failed(message: Str)
proc family_failure() -> Result[Int, LocalError] { Err(LocalError.Failed(message: "bad")) }
proc string_failure() -> Result[Int, Str] { Err("bad") }
let result = retry [] { let _ = family_failure()?; let _ = string_failure()? }

print $result
