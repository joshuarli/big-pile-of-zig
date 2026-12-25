# 3 []
type C = module { export proc e() [process, error, io, time] -> Result[Int, Error] }
let m = module.load(p"mod.xsh")?.require(C)?
run sh -c r"(sleep 0.2; kill -TERM $PPID) >/dev/null 2>&1 &"
let r = try { let n = m.e()?; n }
print (r is Ok(_))
print "no"
### FILE mod.xsh
##! A module that a script loads at run time.
proc quiet() { let _ = [1].len() }
## Calls a function whose value isn't used, then waits.
export proc e() [process, error, io, time] -> Result[Int, Error] { quiet(); time.sleep(400ms); print "after"; Ok(7) }
## The same without the call.
export proc f() [process, error, io, time] -> Result[Int, Error] { time.sleep(400ms); print "after"; Ok(7) }
