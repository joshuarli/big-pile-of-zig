# 3 [hook|error|defer]
on TERM [process, fs, error, io, time, net] {
  print "hook"
  let _ = p"/nope/h".read_text()?
}
defer {
  print "defer"
  exit 0
}
errdefer { print "error" }
run mkfifo f
run sh -c r"(sleep 0.15; kill -TERM $PPID) >/dev/null 2>&1 &"
let _ = spawn run echo a > p"f"
print "never"
