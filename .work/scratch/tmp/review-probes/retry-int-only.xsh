proc int_failure() -> Result[Int, Int] { Err(3) }
let result = retry [] { let _ = int_failure()? }
