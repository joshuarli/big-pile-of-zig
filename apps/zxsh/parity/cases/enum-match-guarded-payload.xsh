enum Level { Info, Fault(Str) }
let level: Level = Info
match level {
  Info => print "info"
  Fault(_) if false => print "fault"
}
