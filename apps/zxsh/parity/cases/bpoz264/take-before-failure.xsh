stream failing() [error] -> Stream[Int] {
  yield 1
  yield "bad".parse_int()?
}
let result: Result[List[Int]] = try { failing() |> take(1) }
match result {
  Ok(values) => print ${values[0]}
  Err(_) => print "caught"
}
