proc first() [io] -> Int { print "first"; -1 }
proc second() [io] -> Int { print "second"; 2 }
stream take(item: UInt = first(), n: Int = second()) [io] -> Stream[Int] { yield n }
let rows = take()
print "ready"
for n in rows { print $n }
