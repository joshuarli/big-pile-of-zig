stream failing() [error] -> Stream[Int] {
  yield 1
  yield "bad".parse_int()?
}
let values = failing()
let result: Result[List[Int]] = try { values |> take(1) }
match result {
  Ok(items) => print ${items[0]}
  Err(_) => print "caught"
}
