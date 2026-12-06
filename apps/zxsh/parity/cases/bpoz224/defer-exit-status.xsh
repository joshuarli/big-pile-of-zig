defer {
  process.kill(process.current_pid()?, "TERM")?
  print "cleanup done"
}
print "body"
exit 5
