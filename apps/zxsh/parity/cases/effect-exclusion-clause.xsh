proc c() [time] { let _ = time.now() }
proc p() [] { without time { c() } }
