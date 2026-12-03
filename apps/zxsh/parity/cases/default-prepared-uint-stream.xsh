proc announce() [io] -> Int { print "default"; 3 }
stream rows(x: Int = announce(), n: UInt = -1) [io] -> Stream[Int] { yield x + n }
let unused = rows()
print "ready"
