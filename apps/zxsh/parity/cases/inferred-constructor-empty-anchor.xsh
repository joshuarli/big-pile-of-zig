type Box[T] = {items: List[T], value: T}
let x = Box(items: [], value: 5)
print ${x.items.len()} $x.value
