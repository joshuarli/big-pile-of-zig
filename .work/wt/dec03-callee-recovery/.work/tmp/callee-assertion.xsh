proc parsed(value: Int) [error] -> Int { assert value == 0, "bad value"; value }
let failed: Result[Int] = try { parsed(1) }
match failed { Ok(_) => { print "unexpected" } Err(failure) => { print $failure.message } }
