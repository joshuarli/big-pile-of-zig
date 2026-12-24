# 0 [wy|bk|d]
on int [process, error, io, time, fs] { print "hook"; exit 0 }
on term [process, error, io, time, fs] { print "hook"; exit 5 }
run sh -c r"(sleep 0.3; kill -TERM $PPID; sleep 0.1; kill -INT $PPID; sleep 0.1; kill -TERM $PPID) >/dev/null 2>&1 &"
defer { with r = fs.tempdir()?, l = fs.lock(p"lk")? { let a = spawn run sleep 0.6 ?; let b = spawn run sleep 0.7 ?; let _ = process.wait_any([a, b])?; print "wy"; print "bk" }; print "d" }
exit 0
