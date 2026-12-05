error LocalError = Bad(message: Str)
proc fail() [] -> Result[Int, LocalError] { Err(LocalError.Bad("kept")) }
proc mid() [error] -> Result[Int, LocalError] {
  let v = fail()?
  return Ok(v)
}
proc k() [io, error] -> Result[Int] {
  let v = mid()?
  return Ok(v)
}
let x = k()?
print $x
