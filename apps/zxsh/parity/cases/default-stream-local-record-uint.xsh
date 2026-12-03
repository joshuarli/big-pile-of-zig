type Box = {value: UInt}
stream rows(item: Box = { let n = -1; {value: n} }) -> Stream[Int] { yield 1 }
let unused = rows()
print "ready"
for item in rows() { print $item }
