error LocalError = Failed(message: Str)
proc family_failure() -> Result[Int, LocalError] { Err(LocalError.Failed(message: "bad")) }
let result: Result[Unit, Error] = retry [] { let _ = family_failure()? }
print $result
