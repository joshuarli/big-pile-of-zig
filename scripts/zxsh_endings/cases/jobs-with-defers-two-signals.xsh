# 3 [end|hook|last]
proc x0() [process] { exit 0 }
on term [io] { print "hook" }
run sh -c r"(sleep 0.3; kill -TERM $PPID; sleep 0.2; kill -INT $PPID) >/dev/null 2>&1 &"
defer { print "last" }
defer { defer { x0() }; let _ = [1, 2] |> par-map(jobs: 2) { |n| defer { run sleep 0.6 }; n } |> collect(); print "c" }
print "end"
