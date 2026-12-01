proc close() [io] { print "closed" }
stream rows() [io] -> Stream[Int] { defer close(); yield 1 }
