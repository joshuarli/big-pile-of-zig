# 3 [error|defer]
defer {
  print "defer"
  exit 0
}
errdefer { print "error" }
var a = run true | run cat
a = run sh -c r"kill -TERM $PPID; sleep 0.3" | run cat
print "never"
