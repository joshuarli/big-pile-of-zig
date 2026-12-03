proc first_default() [io] -> Int { print "first"; -1 }
proc second_default() [io] -> Int { print "second"; 2 }
proc target(a: UInt = first_default(), b: Int = second_default()) [io] -> Int { a + b }
print ${target()}
