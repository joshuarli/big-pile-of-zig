# 0 [hook|error|defer]
on TERM [process, fs, error, io, time, net] {
  print "hook"
  exit 0
}
defer {
  print "defer"
  exit 0
}
errdefer { print "error" }
let kept = [(run sh -c r"kill -TERM $PPID; sleep 0.3" | run cat) is Ok(_) for n in range(2)]
print "never"
