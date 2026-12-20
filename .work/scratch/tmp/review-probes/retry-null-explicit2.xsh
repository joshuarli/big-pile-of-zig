proc null_failure() -> Result[Int, Null] { Err(null) }
let result = retry [] { let _ = null_failure()? }
