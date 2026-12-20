error Stop = Bad(message: Str)
pure ready(x: Int) -> Result[Bool] {
  return Err(Stop.Bad(message: "bad")) when x == 2
  Ok(x == 1)
}
pure choose(x: Int) -> Result[Int] {
  if ready(x)? or ready(2)? { return Ok(3) }
  Ok(4)
}
pure check(x: Int) -> Result[Unit] {
  if ! ready(x)? and ready(2)? { return Ok() }
  Ok()
}
pure typed() -> Result[Bool, Stop] { Err(Stop.Bad(message: "typed")) }
pure same() -> Result[Int, Stop] {
  return Ok(1) unless typed()?
  Ok(0)
}
pure broad() -> Result[Int] {
  if true and typed()? { return Ok(1) }
  Ok(0)
}
pure text() -> Result[Bool, Str] { Err("text") }
pure explicit() -> Result[Int, Str] {
  if ! text()? { return Ok(1) }
  Ok(0)
}
pure implicit() -> Result[Int, Str] {
  if false or text()? { return Ok(1) }
  Ok(0)
}
pure process_ready() -> Result[Bool, ProcessError] { Err(ProcessError.NotFound(message: "missing", status: null)) }
pure process_check() -> Result[Int] {
  if process_ready()? { return Ok(1) }
  Ok(0)
}
print (choose(1)?)
if let Err(e) = choose(0) { print $e.message }
check(1)?
if let Err(e) = check(0) { print $e.message }
if let Err(Stop.Bad {message}) = same() { print $message }
if let Err(e) = broad() { print $e.message }
if let Err(e) = explicit() { print $e }
if let Err(e) = implicit() { print $e }
if let Err(e) = process_check() { print $e.message }
