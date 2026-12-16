##! Result ceremony fixture.
proc helper() -> Result[Unit] {
  return Ok()
}

## Completes successfully.
export proc public() -> Result[Unit, Error] {
  return Ok()
}
