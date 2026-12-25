# 0 [hook|error|defer]
on TERM [process, fs, error, io, time, net] {
  print "hook"
  exit 0
}
defer {
  print "defer"
  let _ = p"/nope/d".read_text()?
}
errdefer { print "error" }
let _ = run.text sh -c r"kill -TERM $PPID; sleep 0.3" | run cat
print "never"
