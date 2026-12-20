proc null_failure() { Err(null) }
let result = retry [] { let _ = null_failure()? }
