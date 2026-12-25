# 3 [hook|error|defer]
on TERM [process, fs, error, io, time, net] {
  print "hook"
}
defer {
  print "defer"
  exit 0
}
errdefer { print "error" }
proc over() -> Bool {
  exit 0
}
let _ = [(run sh -c r"kill -TERM $PPID; sleep 0.3" | run cat) is Ok(_), over()]
print "never"
