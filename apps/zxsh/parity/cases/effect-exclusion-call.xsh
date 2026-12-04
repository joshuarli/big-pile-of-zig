print "before"
proc c() [time] { let _ = time.now() }
proc p() [time] { without time { c() } }
