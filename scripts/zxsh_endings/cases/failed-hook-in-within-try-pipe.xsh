# 3 [hook]
on term [io, process, error] { print "hook"; run false }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
let v = within 5s { let r = try { run sleep 1 | run cat; 1 }; print (r is Ok(_)) }
print "after"
