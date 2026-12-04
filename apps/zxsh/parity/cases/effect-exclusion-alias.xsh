proc clock() [time] { let _ = time.now() }
let chosen = clock
proc p() [time] { without time { chosen() } }
