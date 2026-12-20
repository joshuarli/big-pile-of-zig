error Stop = Bad(message: Str)
pure stop(name: Str) -> Result[Bool] { Err(Stop.Bad(message: name)) }
pure choose(x: Int) -> Result[Int] {
  if x == 0 and (stop("left") or stop("right")) { return Ok(1) }
  if x == 1 or ! stop("last") { return Ok(2) }
  Ok(0)
}
for i in [0,1,2] {
  match choose(i) {
    Ok(value) => print $value
    Err(e) => print $e.message
  }
}
