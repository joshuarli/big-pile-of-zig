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
for _ in [1].to_queue() |> par-map(jobs: 1) { |n| let _ = run.status sh -c r"kill -TERM $PPID; sleep 0.3"; n } { print "round" }
print "never"
