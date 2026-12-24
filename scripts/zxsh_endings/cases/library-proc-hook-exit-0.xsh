# 0 [hook|md]
use lib
on int [process, error, io, time, fs] { print "hook"; exit 5 }
on term [process, error, io, time, fs] { print "hook"; exit 0 }
run sh -c r"(sleep 0.34; kill -TERM $PPID; sleep 0.25; kill -TERM $PPID) >/dev/null 2>&1 &"
if [1].len() == 1 { lib.work(1s); exit 0 }

### FILE lib.xsh
##! Lib.
## Work.
export proc work(d: Duration) [process, error, io, time] { errdefer { print "me" }; defer { run sleep 0.2; print "md" }; run sleep 0.4; print "m" }
