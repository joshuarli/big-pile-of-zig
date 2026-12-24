# 7 [hook|error|defer]
on TERM [process, fs, error, io, time, net] {
  print "hook"
  exit 7
}
defer {
  print "defer"
  exit 0
}
errdefer { print "error" }
for _ in [1, 2].to_queue() |> par-map(jobs: 2) { |n| if n == 1 { let _ = run.status sh -c r"kill -TERM $PPID; sleep 0.3" }; n } { let _ = 1 }
print "never"
