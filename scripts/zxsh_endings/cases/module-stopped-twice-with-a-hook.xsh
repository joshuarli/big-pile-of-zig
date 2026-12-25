# 3 [hook|last]
type W = module { export proc waits() [error, io, time] -> Result[Unit, Error] }
let m = module.load(p"m.xsh")?.require(W)?
on TERM [process, error, io, time] { print "hook"; process.kill(process.current_pid()?, signal: "TERM")?; print "on" }
defer { print "last" }
proc main() -> Result[Unit] {
  run sh -c r"(sleep 0.2; kill -TERM $PPID) >/dev/null 2>&1 &"
  m.waits()?
  print "no"
  Ok()
}
### FILE m.xsh
##! What the script loads.
## Waits.
export proc waits() [error, io, time] -> Result[Unit, Error] { time.sleep(400ms)?; print "after"; Ok() }
