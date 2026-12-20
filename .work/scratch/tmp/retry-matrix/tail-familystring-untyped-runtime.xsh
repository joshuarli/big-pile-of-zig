error LocalError = Failed(message: Str)
var attempts = 0
proc untyped() -> Result[Int] { attempts += 1; Err(error.failure("untyped")) }
proc family_failure() -> Result[Int, LocalError] { attempts += 1; Err(LocalError.Failed(message: "family")) }
proc string_failure() -> Result[Int, Str] { attempts += 1; Err("bad") }
let result = retry [0ms] {
  if attempts == 0 { let _ = string_failure()? }
  if attempts == 1 { let _ = family_failure()? }
  untyped()
}
match result { Ok(_) => print "ok"; Err(error) => print $error.message }
print $attempts
