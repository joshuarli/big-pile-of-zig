type Box[T] = {value: T}
let x: Box[List[Int]] = Box(value: [])
assert x.value == []
