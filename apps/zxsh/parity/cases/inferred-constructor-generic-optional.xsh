type Box[T] = {item: T?, count: Int}
pure inferred(value, count) { Box(item: value, count: count) }
assert inferred("y", 2).item == "y"
assert inferred(7, 3).item == 7
