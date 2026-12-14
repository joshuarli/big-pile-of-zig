enum Level { Info, Warn, Fault(Str) }
const level: Level = Fault("cpu")
match level {
  Info => print "info"
  Fault("disk") => print "disk"
  Warn => print "warn"
}
