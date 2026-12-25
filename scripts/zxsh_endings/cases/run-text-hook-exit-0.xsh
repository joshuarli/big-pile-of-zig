# 0 [h|d]
on TERM [process, fs, error, io] { print "h"; exit 0 }
defer { print "d" }
let r = run.text sh -c r"kill -TERM $PPID; sleep 0.3; echo c"
print "after"
