proc explode() -> Result[Unit] {
  defer { print "cleanup" }
  run false
  Ok()
}

proc forward() -> Result[Unit] {
  explode()
}

forward()
print "unreachable"
