stream failing() [error] -> Stream[Int] {
  yield 1
  yield "bad".parse_int()?
}
let values = failing()
let result: Result[List[Int], Str] = try { values |> collect }
match result {
  Ok(_) => print "ok"
  Err(_) => print "caught"
}
