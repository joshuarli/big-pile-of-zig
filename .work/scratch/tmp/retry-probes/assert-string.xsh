proc string_failure() -> Result[Int, Str] { Err("bad") }
let result = retry [] { assert true; let _ = string_failure()? }
match result { Ok(_) => print "ok"; Err(error) => print $error.message }
