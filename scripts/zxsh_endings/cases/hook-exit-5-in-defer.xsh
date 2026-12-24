# 5 [end|hook]
on term [io, process] { print "hook"; exit 5 }
defer { exit 0 }
defer { run sleep 0.8 }
run sh -c r"(sleep 0.3; kill -TERM $PPID) >/dev/null 2>&1 &"
print "end"
