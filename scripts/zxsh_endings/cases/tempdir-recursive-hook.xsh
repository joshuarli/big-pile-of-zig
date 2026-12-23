# 3 [bd|r0|r1]
proc rec(n: Int) [process, error, io, time] { defer { print f"r{n}" }; if n > 0 { rec(n - 1) } else { run sleep 0.6 }; print "rb" }
on term [process, error, io, time, fs] { rec(1); print "hook" }
run sh -c r"(sleep 0.3; kill -TERM $PPID; sleep 0.4; kill -INT $PPID) >/dev/null 2>&1 &"
let v7: Int = if [1].len() == 1 { tempdir t { defer { print "bd" }; time.sleep(600ms) }; 1 } else { 2 }
print $v7
