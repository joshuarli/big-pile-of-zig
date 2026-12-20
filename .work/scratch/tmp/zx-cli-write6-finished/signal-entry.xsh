on TERM --pre-cancel=45s [io] {
  print "hook"
  exit 130
}
proc cleanup() [error, io] {
  print "cleanup"
  assert false
}
  defer cleanup()
  process.kill(process.current_pid()?, signal: "TERM")
  time.sleep(1s)
