proc f() [fs, error] -> Result[Unit] {
  let held = fs.lock(p"lock", nonblocking: true)?
  defer { print "deferred" }
  exit 4
}
f()?
