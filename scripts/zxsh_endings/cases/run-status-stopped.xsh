# 3 [d]
defer { print "d" }
let r = run.status sh -c r"kill -TERM $PPID; sleep 0.3; echo c"
print "after"
