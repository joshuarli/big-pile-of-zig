type Box[T] = {value: T?}
let a: Box[Int?] = {value: 3}
if a.value != null { let n: Int = a.value }
print "x"
