stream failing() [error] -> Stream[Int] { yield "bad".parse_int()? }
proc capture(values: Stream[Int]) [] -> Result[List[Int], Str] { try { values |> collect } }
match capture(failing()) { Ok(_) => print "ok"; Err(_) => print "caught" }
