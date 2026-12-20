proc int_failure() -> Result[Int, Int] { Err(1) }
let result = retry [] { let _ = int_failure()? }
match result { Ok(_) => print "ok"; Err(_) => print "err" }
