print "before"
proc probe(source: Path) [error] { let _ = source.read_lines() }
