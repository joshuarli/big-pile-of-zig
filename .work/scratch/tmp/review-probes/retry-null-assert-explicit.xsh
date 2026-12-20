proc null_failure() -> Result[Int, Null] { Err(null) }
let result = retry [] { assert true; let _ = null_failure()? }
