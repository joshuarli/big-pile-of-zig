stream failing() [error] -> Stream[Int] {
  yield 1
  yield "bad".parse_int()?
}
let result: Result[List[Int]] = try { failing() |> collect }
match result {
  Ok(_) => print "ok"
  Err(_) => print "caught"
}
