error LocalError = Bad(message: Str)
proc fail() [] -> Result[Unit, LocalError] { Err(LocalError.Bad("kept")) }
proc c() [io, error] {
  fail()?
  print "no"
}
proc b() [io, error] -> Int {
  c()
  return 1
}
let x = b()
print $x
