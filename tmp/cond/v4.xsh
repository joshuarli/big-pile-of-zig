error Stop = Bad(message: Str)
proc release(x: Int) [error] -> Result[Unit] {
  return Err(Stop.Bad(message: "not released")) when x == 2
  Ok()
}
proc d(x: Int) [error] {
  defer release(x)
  print "body"
}
d(2)
