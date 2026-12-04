enum Level { Info, Warn, Fault(Str) }
let level: Level = Info
match level { Info => print "info" }
