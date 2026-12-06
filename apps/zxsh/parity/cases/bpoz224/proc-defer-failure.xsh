proc f() [io, process, error] -> Result[Unit] {
  defer {
    process.kill(process.current_pid()?, "TERM")?
    print "inner cleanup"
  }
  error.fail("f failed")?
  print "unreachable"
}
defer { print "outer cleanup" }
f()?
print "after f"
