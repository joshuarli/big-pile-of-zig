proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
let result = retry [] { let _ = untyped()? }
match result { Ok(_) => print "ok"; Err(_) => print "err" }
