proc first() [io] -> Int { print "first"; -1 }
proc second() [io] -> Int { print "second"; 2 }
let values: List[UInt] = [first(), second()]
