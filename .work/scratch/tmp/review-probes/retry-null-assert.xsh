proc null_failure() { Err(null) }
let result = retry [] { assert true; let _ = null_failure()? }
