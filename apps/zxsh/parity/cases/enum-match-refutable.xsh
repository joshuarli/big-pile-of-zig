enum Level { Info, Warn, Fault(Str) }
const level: Level = Warn
const quiet = true
match level {
  Info => print "info"
  Warn if quiet => print "quiet"
  Fault("disk") => print "disk"
}
