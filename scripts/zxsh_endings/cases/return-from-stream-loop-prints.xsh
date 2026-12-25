# 3 [p]
stream sq(n: Int) [process, error, io, time, fs] -> Stream[Int] { for i in [1, 2] { yield i } }
proc f() [process, error, io, time, fs] -> Int { for i in sq(1) { defer { let w = run.status sleep 0.6; print "p" }; return 5 }; return 6 }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
print f"{f()}"
