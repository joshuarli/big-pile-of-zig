on INT [io, process, error] {
  defer { print "hook cleanup" }
  process.kill(process.current_pid()?, "TERM")?
  print "after second"
  exit 130
}
defer { print "outer" }
process.kill(process.current_pid()?, "INT")?
