proc source() [io] { defer { print "cleanup" }; print "source"; let n = 0; print ${1 / n} }
proc later() [io] -> Int { print "later"; 2 }
proc accept(value = source()?, other = later()) -> Unit { print "body" }
accept()
