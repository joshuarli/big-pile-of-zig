error LocalError = Bad(message: Str)
proc fail() [] -> Result[Int, LocalError] { Err(LocalError.Bad("kept")) }
proc kept() [io, error] -> Result[Int] {
  let value = fail()?
  return Ok(value)
}
let r = kept()
print ${r is Err(LocalError.Bad)}
match r {
  Ok(_) => print "ok"
  Err(problem) => print $problem.message
}
