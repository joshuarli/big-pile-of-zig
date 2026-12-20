stream failing() [error] -> Stream[Int] { yield 1 }
let values = failing()
let result: Result[List[Int], Str] = try { values |> collect }
match result { Ok(_) => print "ok"; Err(_) => print "caught" }
