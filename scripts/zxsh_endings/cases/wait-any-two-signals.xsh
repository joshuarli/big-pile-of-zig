# 3 []
on term [process, error, io, time] { print "hook"; exit 0 }
run sh -c r"(sleep 0.34; kill -TERM $PPID; sleep 0.1; kill -TERM $PPID) >/dev/null 2>&1 &"
if true { let a = spawn run sleep 0.8 ?; let _ = process.wait_any([a])?; print "wy"; print "in" }
print "after"
