proc child() [io] -> Int { print "child"; 1 }
proc parent() [io] -> Int { child() }
print ${parent()}
