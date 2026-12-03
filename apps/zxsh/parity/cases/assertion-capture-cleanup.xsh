proc clean() [io] { print "cleanup" }
let condition = false
let result = try { defer clean(); assert condition, "failed" }
match result { Ok(_) => print "unexpected"; Err(e) => print $e.message }
