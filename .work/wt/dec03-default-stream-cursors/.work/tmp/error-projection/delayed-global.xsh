pure identity(value) { value }
pure materialize(items: List[Int]) -> Int { items.len() }
let stored = identity([])
print ${materialize(stored)}
