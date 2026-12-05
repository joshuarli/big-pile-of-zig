type Box[T] = {value: T?}
let a: Box[Int] = {value: 3}
print ${a.value ?? 4}
let b: Box[Int?] = {value: null}
let x: Int? = b.value
print "done"
