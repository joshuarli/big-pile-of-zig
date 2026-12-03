pure first() -> Int { -1 }
proc second() [io] -> Int { print "second"; 2 }
stream take(item: UInt? = { let n = first(); n }, n: Int = second()) [io] -> Stream[Int] { yield n }
let rows = take()
print "ready"
for n in rows { print $n }
