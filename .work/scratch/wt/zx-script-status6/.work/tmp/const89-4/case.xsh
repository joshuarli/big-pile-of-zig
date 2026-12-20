type Box[T] = {value: T}
const outer: Box[List[Int]] = Box(value: inner)
const inner = []
print ${outer.value}
