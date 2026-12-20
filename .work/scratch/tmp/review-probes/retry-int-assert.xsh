proc int_failure() -> Result[Int, Int] { Err(3) }
let result = retry [] { assert true; let _ = int_failure()? }
