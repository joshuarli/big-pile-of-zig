print "must not run"
proc denied(value: Path) [fs, error] { let _ = env.PATH.prepend(value) }
