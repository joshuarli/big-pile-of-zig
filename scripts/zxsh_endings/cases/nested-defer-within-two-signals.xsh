# 3 [o]
proc x0() [process] { exit 0 }
run sh -c r"(sleep 0.3; kill -TERM $PPID; sleep 0.2; kill -INT $PPID) >/dev/null 2>&1 &"
defer { defer { let q = within 5s { run sleep 0.6 }; print (q is Ok(_)); print "c" }; print "o" }
x0()
