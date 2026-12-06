on TERM [io] { print "hook"; exit 42 }
defer {
  print "cleanup start"
  process.kill(process.current_pid()?, "TERM")?
  p"step2".write("x")?
  print "cleanup done"
}
print "body"
