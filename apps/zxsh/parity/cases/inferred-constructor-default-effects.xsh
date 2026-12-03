type Box[T] = {value: T}
proc make() [io] -> Int { print "default"; 4 }
proc read(box = Box(value: make())) [io] -> Int { box.value }
print ${read(Box(value: 9))}
print ${read()}
