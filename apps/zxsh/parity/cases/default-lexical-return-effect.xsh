proc cleanup() [io, error] -> Unit { print "cleanup" }
proc choose(value = { defer cleanup(); 1 }) [io] -> Int { value }
print ${choose()}
