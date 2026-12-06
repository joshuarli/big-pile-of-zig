defer {
  print "cleanup start"
  process.kill(process.current_pid()?, "TERM")?
  time.sleep(50ms)
  p"step2".write("x")?
  print "cleanup done"
}
process.kill(process.current_pid()?, "TERM")?
print "body"
