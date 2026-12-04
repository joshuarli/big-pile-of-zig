enum Level { Info, Warn }
pure label(level: Level) -> Str {
  match level {
    Info => "info",
    Warn => "warn",
  }
}
assert label(Info) == "info"
assert label(Warn) == "warn"
var seen = ""
match Warn {
  Info => seen = "info"
  Warn if false => seen = "guarded"
  Warn => seen = "warn"
}
assert seen == "warn"
match Warn {
  Info => print "wrong"
  other => print "caught"
}
