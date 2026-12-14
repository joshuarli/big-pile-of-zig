pure ready() -> Result[Bool] { Ok(true) }
pure check() -> Result[Unit] {
  if ! ready() { return Ok() }
  Ok()
}
print "done"
