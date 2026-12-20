proc nested_failure() { Err(Err("bad")) }
let result = retry [] { assert true; let _ = nested_failure()? }
