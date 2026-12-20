proc union_failure() -> Result[Int, Union[Str, Int]] { Err("bad") }
let result = retry [] { let _ = union_failure()? }
match result { Ok(_) => print "ok"; Err(_) => print "err" }
