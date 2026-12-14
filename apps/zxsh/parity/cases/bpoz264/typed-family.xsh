error Problem = Bad(message: Str)
stream failing() [error] -> Stream[Int] { yield "bad".parse_int()? }
let values = failing()
let result: Result[List[Int], Problem] = try { values |> collect }
match result { Ok(_) => print "ok"; Err(_) => print "caught" }
