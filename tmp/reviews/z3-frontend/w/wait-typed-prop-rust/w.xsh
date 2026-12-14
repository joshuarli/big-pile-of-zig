proc f() -> Result[Unit, ProcessError] {
  let h = spawn run sleep 0
  let s = wait h?
  Ok()
}
f()?
print "ok"
