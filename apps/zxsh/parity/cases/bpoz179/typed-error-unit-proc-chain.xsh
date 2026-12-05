error LocalError = Bad(message: Str)
proc fail() [] -> Result[Int, LocalError] { Err(LocalError.Bad("kept")) }
proc mid() [error] -> Result[Int, LocalError] {
  let v = fail()?
  return Ok(v)
}
proc c() [io, error] {
  let v = mid()?
  print $v
}
proc b() [io, error] -> Int {
  c()
  return 1
}
let x = b()
print $x
