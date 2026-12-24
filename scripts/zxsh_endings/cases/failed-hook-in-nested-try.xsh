# 3 [hook|last]
on term [io, process, error] { print "hook"; let z = p"/nope/x".read_text()? }
defer { print "last" }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
let r = try { let q = try { run sleep 1 | run cat; 1 }; print (q is Ok(_)); 2 }
print (r is Ok(_))
print "after"
