enum Level { Info, Warn }
let level: Level = Info
match level {
  Info => print "info"
  Warn if false => print "warn"
}
