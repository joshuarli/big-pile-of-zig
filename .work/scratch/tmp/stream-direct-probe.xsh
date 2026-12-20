stream failing() [error] -> Stream[Int] { yield 1 }
let result: Result[List[Int], Str] = try { failing() |> collect }
match result { Ok(_) => print "ok"; Err(_) => print "caught" }
