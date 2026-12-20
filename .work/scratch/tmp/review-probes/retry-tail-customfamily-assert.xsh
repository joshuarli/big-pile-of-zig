error LocalError = Failed(message: Str)
proc family_failure() -> Result[Int, LocalError] { Err(LocalError.Failed(message: "bad")) }
let result = retry [] { assert true; family_failure() }
