type Box[T] = {item: T?, count: Int}
pure make(value) -> Box[Str] { Box(item: value, count: 1) }
let result = make(1)
