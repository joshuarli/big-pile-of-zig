# 0 [hook|inner|error|defer]
on TERM [process, fs, error, io, time, net] {
  print "hook"
  exit 0
}
defer {
  print "defer"
  let _ = p"/nope/d".read_text()?
}
errdefer { print "error" }
cli main() -> Result[Unit] {
  defer { print "inner" }
  run sh -c r"kill -TERM $PPID; sleep 0.3"
  print "never"
  Ok()
}
