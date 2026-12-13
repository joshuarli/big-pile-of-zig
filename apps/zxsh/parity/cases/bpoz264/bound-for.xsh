stream failing() [error] -> Stream[Int] {
  yield 1
  yield "bad".parse_int()?
}
let values = failing()
let result: Result[Unit] = try {
  for value in values { print $value }
}
match result {
  Ok(_) => print "ok"
  Err(_) => print "caught"
}
