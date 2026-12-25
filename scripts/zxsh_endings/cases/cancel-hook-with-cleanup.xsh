# 3 [dd]
proc mk(d: Str) [process, error, io, time] -> Result[ProcessHandle, Error] { let q = spawn run sleep $d ?; Ok(q) }
proc edf() [process, error, io, time] { errdefer { run sleep 0.1; print "ed" }; defer { print "dd" }; run sleep 0.6; print "eb" }
on term [process, error, io, time, fs] { edf(); exit 6 }
run sh -c r"(sleep 0.3; kill -TERM $PPID; sleep 0.05; kill -INT $PPID) >/dev/null 2>&1 &"
let h = mk("2")?; time.sleep(400ms); h.cancel(signal: "TERM", kill_after: 100ms)?; print "cn"
print "x1"
print "x2"
