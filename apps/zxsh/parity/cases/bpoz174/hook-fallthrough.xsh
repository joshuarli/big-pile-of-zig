on TERM [io] { print "hook" }
defer { print "cleanup" }
process.kill(process.current_pid()?, "TERM")?
print "after"
