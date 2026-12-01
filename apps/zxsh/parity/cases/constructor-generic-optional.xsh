type Box[T] = {item: T?, count: Int}
pure make(value, count) { Box(item: value, count: count) }
print ${make("y", 3).item ?? ""} ${make(7, 3).item ?? 0}
