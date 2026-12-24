# 3 [g]
proc g() [process, error, io, time] { defer { run sleep 0.6; print "gd" }; print "g" }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
defer { g(); print "c" }
exit 0
