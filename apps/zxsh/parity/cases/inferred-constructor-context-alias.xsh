type Box[T] = {value: T?}
type IntBox = Box[Int]
let box: IntBox = Box(value: null)
assert box.value == null
