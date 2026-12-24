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
run sh -c r"(sleep 0.15; kill -TERM $PPID) >/dev/null 2>&1 &"
wait until false within 600ms every 20ms
print "never"
