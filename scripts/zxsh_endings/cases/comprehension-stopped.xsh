# 3 [hook|error|defer]
on TERM [process, fs, error, io, time, net] {
  print "hook"
  exit 0
}
defer {
  print "defer"
  let _ = p"/nope/d".read_text()?
}
errdefer { print "error" }
let _ = [(run sh -c r"kill -TERM $PPID; sleep 0.3" | run cat) is Ok(_) for n in [1]]
print "never"
