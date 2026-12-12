stream failing() [] -> Stream[Int] { yield 1 }
proc capture(values: Stream[Int]) [] -> Result[List[Int], Str] { try { values |> collect } }
match capture(failing()) { Ok(_) => print "ok"; Err(_) => print "caught" }
