proc take(v: UInt) [io] -> UInt { print "body"; v }
let f: proc(v: UInt) [io] -> UInt = take
let x: Int = -1
print f(x)
