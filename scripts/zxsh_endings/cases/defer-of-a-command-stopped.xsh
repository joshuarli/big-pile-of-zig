# 0 [hook|defer]
on TERM [process, fs, error, io, time, net] {
  print "hook"
  exit 0
}
defer {
  print "defer"
  exit 0
}
errdefer { print "error" }
defer run sh -c r"kill -TERM $PPID; sleep 0.3"
