proc assertion_failure() -> Result[Int, AssertionError] { Err(AssertionError.Failed(message: "bad")) }
let result = retry [] { assert true; assertion_failure() }
