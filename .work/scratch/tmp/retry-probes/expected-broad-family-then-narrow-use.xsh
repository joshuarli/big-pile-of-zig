error LocalError = Failed(message: Str)
proc family_failure() -> Result[Int, LocalError] { Err(LocalError.Failed(message: "bad")) }
proc take_typed(value: Result[Unit, LocalError]) { print "typed" }
let result: Result[Unit, Error] = retry [] { let _ = family_failure()? }
take_typed(result)
