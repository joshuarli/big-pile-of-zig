# 3 [hook|false|c]
on term [io, process, error] { print "hook"; run false }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
defer { run false }
defer { let q = try { run sleep 0.6 }; print (q is Ok(_)); print "c" }
exit 7
