proc f() [process, error] -> Result[Unit, ProcessError] {
  let h = spawn run true
  let s = (wait h)?
  Ok()
}
f()?
print "ok"
