proc nested_failure() { Err(Err("bad")) }
let result = retry [] { let _ = nested_failure()? }
