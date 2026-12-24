# 3 [end]
run sh -c r"(sleep 0.3; kill -TERM $PPID; sleep 0.2; kill -INT $PPID) >/dev/null 2>&1 &"
defer { exit 0 }
defer { time.sleep(600ms); print "c" }
print "end"
