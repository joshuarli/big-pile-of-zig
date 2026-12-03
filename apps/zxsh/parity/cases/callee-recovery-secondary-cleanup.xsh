proc parsed() [error] -> Int { defer { assert false, "secondary" }; "bad".parse_int()? }
let failed: Result[Int] = try { parsed() }
match failed { Ok(_) => { print "unexpected" } Err(failure) => { print $failure.message } }
