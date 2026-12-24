# 3 [d|d]
proc nothing() { let x = 1 }
proc down(n: Int) { nothing(); defer { nothing(); print "d" }; if n > 0 { down(n - 1); print "no" } else { time.sleep(500ms); print "no" }; nothing() }
run sh -c r"(sleep 0.2; kill -TERM $PPID) >/dev/null 2>&1 &"
for i in [1, 2] { nothing(); down(1); nothing(); print "no" }
