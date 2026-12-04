print "must not run"
proc denied(source: Path) [error] { let _ = source.touch_from(source) }
