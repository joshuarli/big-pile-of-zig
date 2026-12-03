pure first() -> Int { -1 }
proc second() [io] -> Int { print "second"; 2 }
proc take(item: UInt? = { let n = first(); n }, n: Int = second()) [io] -> Int { n }
print ${take()}
