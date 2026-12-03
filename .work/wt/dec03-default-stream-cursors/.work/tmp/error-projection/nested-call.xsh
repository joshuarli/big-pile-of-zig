pure materialize(items: List[Int]) -> Int { items.len() }
pure identity(value) { value }
print ${materialize(identity([]))}
