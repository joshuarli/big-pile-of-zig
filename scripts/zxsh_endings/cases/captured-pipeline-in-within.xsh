# 3 [error|defer]
defer {
  print "defer"
  exit 0
}
errdefer { print "error" }
let _ = within 100ms {
  let _ = run.text sh -c r"kill -TERM $PPID; sleep 0.3" | run cat
  print "never"
}
print "never"
