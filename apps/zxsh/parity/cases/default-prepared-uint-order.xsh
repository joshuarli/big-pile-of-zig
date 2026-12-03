proc announce() [io] -> Int { print "default"; 3 }
proc apply(x: Int = announce(), n: UInt = -1) [io] -> Int { x + n }
print ${apply()}
