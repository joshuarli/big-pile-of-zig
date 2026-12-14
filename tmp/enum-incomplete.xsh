enum Level { Info, Warn }
proc test_it(l: Level) [] { match l { Info => print "i" } }
