error LocalError = Failed(message: Str)
proc family_failure() -> Result[Int, LocalError] { Err(LocalError.Failed(message: "bad")) }
let result = retry [0ms] { assert false; family_failure() }
reveal_type(result)
