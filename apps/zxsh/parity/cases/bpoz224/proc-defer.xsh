proc f() [io, process, error, fs] -> Result[Unit] {
  defer {
    process.kill(process.current_pid()?, "TERM")?
    p"inner".write("x")?
    print "inner cleanup done"
  }
  print "f body"
}
defer { print "outer cleanup" }
f()?
print "after f"
