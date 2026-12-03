proc provide() [io] -> Int { print "default"; -1 }
stream rows(item: UInt = provide()) [io] -> Stream[UInt] { yield item }
let unused = rows()
let delayed = rows()
print ready
for item in delayed { print $item }
