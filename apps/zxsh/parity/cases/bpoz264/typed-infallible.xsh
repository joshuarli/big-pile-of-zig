stream values() [] -> Stream[Int] { yield 1 }
let cursor = values()
let result: Result[List[Int], Str] = try { cursor |> collect }
match result { Ok(_) => print "ok"; Err(_) => print "caught" }
