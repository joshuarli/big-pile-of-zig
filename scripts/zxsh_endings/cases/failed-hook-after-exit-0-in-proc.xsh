# 3 [c|false|fd|hook]
proc x0() [process] { exit 0 }
proc fx() [process, error, io, time] { defer { print "fd" }; x0(); print "n" }
on term [io, process, error] { print "hook"; run false }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
defer { run false }
defer { let q = try { run sleep 0.6 }; print (q is Ok(_)); print "c" }
fx()
