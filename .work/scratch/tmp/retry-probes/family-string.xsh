error LocalError = Failed(message: Str)
proc family_failure() -> Result[Int, LocalError] { Err(LocalError.Failed(message: "family")) }
proc string_failure() -> Result[Int, Str] { Err("bad") }
let result = retry [] { let _ = family_failure()?; let _ = string_failure()? }
match result { Ok(_) => print "ok"; Err(LocalError.Failed {message}) => print $message; Err(_) => print "other" }
