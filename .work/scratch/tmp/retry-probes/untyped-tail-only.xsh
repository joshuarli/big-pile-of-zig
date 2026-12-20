proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
let result = retry [] { untyped() }
match result { Ok(_) => print "ok"; Err(_) => print "err" }
