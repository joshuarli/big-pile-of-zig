type Box[T] = {value: T}
let raw: Any = 7
let unknown = Box(value: raw)
