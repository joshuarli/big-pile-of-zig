# 3 [2|g|g|got|got]
run sh -c r"flock lk sleep 1.1 >/dev/null 2>&1 &"
run sleep 0.1
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
proc g() [process, error, io, time, fs] { with l = fs.lock(p"lk")? { print "got" }; print "g" }
proc f() [process, error, io, time, fs] { defer { let l = [1, 2] |> par-map(jobs: 2) { |n| g(); n } |> collect(); print (l.len()) }; run sleep 0.6 }
f()
print "after"
run sh -c "echo w > out"
