# 3 [b|hook]
proc rec2(n: Int) [process, error, io, time] { defer { run sleep 0.15; print f"q{n}" }; if n > 0 { rec2(n - 1) } else { run sleep 0.6 } }
on term [process, error, io, time, fs] { print "hook"; exit 0 }
run sh -c r"(sleep 0.34; kill -TERM $PPID; sleep 0.05; kill -INT $PPID) >/dev/null 2>&1 &"
cd (p"/tmp") { defer { rec2(1); print "d" }; print "b" }
print "after"
