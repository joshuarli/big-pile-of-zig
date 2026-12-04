enum Level { Info, Warn, Fault(Str) }
pure label(level: Level) -> Str {
  match level {
    Info => "info",
    Fault(_) | .Warn => "loud",
  }
}
assert label(Info) == "info"
assert label(Warn) == "loud"
assert label(Fault("disk")) == "loud"
assert label(Fault("other")) == "loud"
print "ok"
