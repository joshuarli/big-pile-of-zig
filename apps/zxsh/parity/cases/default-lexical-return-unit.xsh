proc choose(value = if true { defer { print "cleanup" }; return } else { 4 }) [io] -> Unit { print "body" }
choose()
print "done"
