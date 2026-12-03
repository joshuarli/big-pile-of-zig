proc first() [io] -> Int { print "first"; -1 }
proc second() [io] -> Int { print "second"; 2 }
proc take(item: UInt = first(), n: Int = second()) [io] -> Int { n }
print ${take()}
