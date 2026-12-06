on SIGINT [io, process] {
  defer { print "local cleanup" }
  print "interrupt"
  exit 130
}
on TERM [io, process] { print "term"; exit 143 }
defer { print "outer cleanup" }
process.kill(process.current_pid()?, signal: "INT")?
print "after"
