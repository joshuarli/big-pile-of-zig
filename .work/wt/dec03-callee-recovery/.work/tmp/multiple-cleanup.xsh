proc parsed() [error] -> Int { "bad".parse_int()? }
proc middle() [io,error] -> Int { defer { print "middle" }; parsed() }
let failed: Result[Int] = try { middle() }
assert failed is Err(_)
