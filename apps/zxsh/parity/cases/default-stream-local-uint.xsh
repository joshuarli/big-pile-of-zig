stream rows(item: UInt = { let n = -1; n }) -> Stream[UInt] { yield item }
let unused = rows()
print "ready"
for item in rows() { print $item }
