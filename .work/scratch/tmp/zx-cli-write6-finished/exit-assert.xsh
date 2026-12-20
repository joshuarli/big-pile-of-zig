on TERM --pre-cancel=45s [io] {
  print "hook"
  exit 130
}
proc cleanup() [error, io] {
  print "cleanup"
  assert false
}
proc work() [error, process, io, time] {
  defer cleanup()
  exit 130
}
work()
