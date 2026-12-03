proc source() [io] -> List[Int] { print "source"; [1, 2, 3] }
proc start() [io] -> Int { print "start"; 1 }
let result = source()[start()..]
assert result == [2, 3]
