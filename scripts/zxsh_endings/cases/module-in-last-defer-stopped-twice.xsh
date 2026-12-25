# 0 [hook|last]
type M = module { export proc f() [process, fs, error, io, time] -> Result[Int, Error] }
let m = module.load(p"mod.xsh")?.require(M)?
on term [process, error, io, time] { print "hook"; run sleep 0.2; print "on" }
defer { print "last" }
run sh -c r"(sleep 0.2; kill -TERM $PPID; sleep 0.1; kill -TERM $PPID) >/dev/null 2>&1 &"
defer { let n = m.f()?; print "done" }
exit 0
### FILE mod.xsh
##! What the script loads.
## Waits.
export proc f() [process, fs, error, io, time] -> Result[Int, Error] { time.sleep(400ms); let _ = p"a".write("x"); Ok(7) }
