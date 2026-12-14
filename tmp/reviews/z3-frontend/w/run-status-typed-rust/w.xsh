proc f() -> Result[Unit, ProcessError] {
  run true
  Ok()
}
f()?
print "ok"
