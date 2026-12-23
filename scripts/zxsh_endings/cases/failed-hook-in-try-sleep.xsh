# 3 [end|hook]
on term [io, process, error] { print "hook"; assert 1 == 2 }
defer { let r = try { time.sleep(1s); 1 }; print (r is Ok(_)) }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
print "end"
