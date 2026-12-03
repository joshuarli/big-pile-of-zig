proc first() [io] -> Int { print "first"; 3 }
proc second() [io] -> Int { print "second"; 8 }
proc count(item: UInt = first(), n: Int = second()) [io] -> Int { item + n }
stream rows(item: UInt = first(), n: Int = second()) [io] -> Stream[Int] { yield item + n }
print ${count()}
let staged = rows()
print "ready"
for n in staged { print $n }
