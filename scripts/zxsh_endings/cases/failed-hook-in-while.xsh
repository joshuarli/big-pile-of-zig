# 3 [hook|last]
on term [io, process, error] { print "hook"; assert 1 == 2 }
defer { print "last" }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
var i = 0
while i < 3 { i += 1; let r = try { run sleep 1 | run cat; 1 }; print (r is Ok(_)); time.sleep(100ms) }
print "after"
