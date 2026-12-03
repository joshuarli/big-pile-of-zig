type Box[T] = {items: Map[T], value: T}
let x = Box(items: {}, value: 5)
print ${x.items.len()} $x.value
