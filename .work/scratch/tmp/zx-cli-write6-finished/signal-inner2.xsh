on TERM --pre-cancel=45s [error, io] {
  defer { assert false }
  print "hook"
  exit 130
}
proc cleanup() [error, io] {
  print "cleanup"
  assert false
}
proc work() [error, process, io, time] {
  process.kill(process.current_pid()?, signal: "TERM")
  time.sleep(1s)
}
work()
