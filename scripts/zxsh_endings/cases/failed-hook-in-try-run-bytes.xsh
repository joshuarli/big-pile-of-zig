# 3 [end|hook]
on term [io, process, error] { print "hook"; assert 1 == 2 }
defer { let r = try { let q = run.bytes sleep 1; 1 }; print (r is Ok(_)) }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
print "end"
