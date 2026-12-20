error LocalError = Failed(message: Str)
var attempts = 0
proc family_failure() -> Result[Int, LocalError] { attempts += 1; Err(LocalError.Failed(message: "family")) }
proc string_failure() -> Result[Int, Str] { attempts += 1; Err("bad") }
let result = retry [0ms] {
  if attempts == 0 {
    let _ = string_failure()?
  } else {
    let _ = family_failure()?
  }
}
match result { Ok(_) => print "ok"; Err(LocalError.Failed {message}) => print $message; Err(_) => print "other" }
print $attempts
