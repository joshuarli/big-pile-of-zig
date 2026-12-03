proc announce() [io] -> Int { print "default"; 3 }
stream apply(x: Int = announce(), n: UInt = -1) [io] -> Stream[Int] { yield x + n }
let rows = apply()
for n in rows { print $n }
