# 0 [e]
proc w() { let x = 1 }
proc main() -> Int { w(); defer { run sh -c r"(sleep 0.2; kill -TERM $PPID) >/dev/null 2>&1 &"; w(); time.sleep(500ms); print "e"; w() }; 0 }
