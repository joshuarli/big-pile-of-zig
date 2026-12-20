type Box[T] = {value: T}
const a = Box(value: 3)
const b: Box[Str] = Box(value: a.value)
