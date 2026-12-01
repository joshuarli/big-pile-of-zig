proc side() [io] -> Int { print "side"; 1 }
pure select(value = side()) -> Int { value }
print ${select()}
