stream failing() [error] -> Stream[Int] { yield "bad".parse_int()? }
let result: Result[Unit, Str] = try { for value in failing() { print $value } }
match result { Ok(_) => print "ok"; Err(_) => print "caught" }
