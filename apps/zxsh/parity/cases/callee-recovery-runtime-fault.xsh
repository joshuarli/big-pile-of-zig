proc bad(xs: List[Int]) [error] -> Int { xs[99] }
let failed: Result[Int] = try { bad([1]) }
match failed { Ok(_) => { print "unexpected" } Err(failure) => { print $failure.message } }
