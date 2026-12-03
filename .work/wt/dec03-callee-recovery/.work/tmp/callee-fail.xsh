proc parsed(value: Int) [error] -> Int { fail "failed!" }
let failed: Result[Int] = try { parsed(1) }
match failed { Ok(_) => { print "unexpected" } Err(failure) => { print $failure.message } }
