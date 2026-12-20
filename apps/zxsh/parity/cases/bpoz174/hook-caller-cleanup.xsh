on TERM --pre-cancel=5s [io] {
  print "hook"
  exit 130
}

proc work() [error, process] {
  defer { assert false, "caller cleanup" }
  process.kill(process.current_pid()?, signal: "TERM")?
}
work()
