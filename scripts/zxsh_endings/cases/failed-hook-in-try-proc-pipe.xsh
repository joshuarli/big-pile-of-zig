# 3 [end|hook]
proc fp() [process, error] { run sleep 1 | run cat }
on term [io, process, error] { print "hook"; let z = p"/nope/x".read_text()? }
defer { let r = try { fp(); 1 }; print (r is Ok(_)) }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
print "end"
