enum Level { Info, Warn }
let level: Level = Warn
match level {
  .Info => print "info"
  else => print "other"
}
