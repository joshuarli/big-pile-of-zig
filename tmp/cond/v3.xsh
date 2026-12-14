error Stop = Bad(message: Str)
proc release(x: Int) [error] -> Result[Unit] {
  return Err(Stop.Bad(message: "not released")) when x == 2
  Ok()
}
proc d(x: Int) [error] -> Result[Int] {
  defer release(x)
  Ok(x)
}
if let Err(e) = d(2) { print "caught" }
