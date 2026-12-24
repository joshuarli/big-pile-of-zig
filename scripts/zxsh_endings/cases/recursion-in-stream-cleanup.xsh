# 3 [1|hook|q0]
proc rec2(n: Int) [process, error, io, time] { defer { run sleep 0.15; print f"q{n}" }; if n > 0 { rec2(n - 1) } else { run sleep 0.6 } }
stream sx(n: Int) [process, error, io, time] -> Stream[Int] { defer { rec2(1); print "xd" }; yield 1; yield 2 }
on term [process, io] { print "hook"; exit 0 }
run sh -c r"(sleep 0.3; kill -TERM $PPID; sleep 0.25; kill -TERM $PPID) >/dev/null 2>&1 &"
for i in sx(1) { print $i; break }
print "after"
