type Box[T] = {value: T, items: List[T]? = []}
let box = Box(value: "x")
assert box.items != null
