proc parsed() [error] -> Result[Int] { ctx "callee" { Ok("bad".parse_int()?) } }
let outside: Result[Int] = ctx "caller" { parsed() }
match outside { Ok(_) => { print "unexpected" } Err(failure) => { print $failure.message } }
