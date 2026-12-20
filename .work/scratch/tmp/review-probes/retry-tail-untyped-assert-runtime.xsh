proc untyped() -> Result[Int] { Err(error.failure("untyped")) }
let result = retry [] { assert true; untyped() }
match result { Ok(_) => print "ok"; Err(_) => print "err" }
