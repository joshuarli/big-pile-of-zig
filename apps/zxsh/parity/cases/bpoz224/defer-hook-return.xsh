on INT [io] { print "hook" }
proc f() [io, process, error] -> Result[Unit] {
  defer {
    process.kill(process.current_pid()?, "INT")?
    print "inner cleanup"
  }
  print "f body"
}
defer { print "outer cleanup" }
f()?
print "after f"
