proc parsed(value: Any) [error] -> Int { value.require(Int)? }
let failed: Result[Int] = try { parsed("bad") }
match failed { Ok(_) => { print "unexpected" } Err(failure) => { print $failure.message } }
