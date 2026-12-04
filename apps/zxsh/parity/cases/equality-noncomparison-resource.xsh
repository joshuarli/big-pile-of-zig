pure keep(value) { value }
proc main() [fs, error] { let db = sqlite.memory()?; let retained = keep(db); retained.close()?; print "closed" }
