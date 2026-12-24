# 3 [at]
run sh -c r"(sleep 0.34; kill -TERM $PPID) >/dev/null 2>&1 &"
let x = {a: try { defer { print "at" }; run sleep 0.9; 1 }, b: run.text sleep 12}
print "after"
