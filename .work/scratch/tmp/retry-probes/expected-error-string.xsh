proc string_failure() -> Result[Int, Str] { Err("bad") }
let result: Result[Unit, Error] = retry [] { let _ = string_failure()? }
match result { Ok(_) => print "ok"; Err(_) => print "err" }
