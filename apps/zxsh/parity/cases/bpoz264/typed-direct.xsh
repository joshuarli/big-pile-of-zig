stream failing() [error] -> Stream[Int] { yield "bad".parse_int()? }
let result: Result[List[Int], Str] = try { failing() |> collect }
match result { Ok(_) => print "ok"; Err(_) => print "caught" }
