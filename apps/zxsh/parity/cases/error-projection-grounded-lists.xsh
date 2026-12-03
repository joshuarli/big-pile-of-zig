type Input = {inner: List[Int]}
pure identity(value) { value }
pure materialize(items: List[Int]) -> Int { items.len() }
pure consume(value: Input) -> Int { materialize(value.inner) }
pure choose(left, right, prefer: Bool) { if prefer { left } else { right } }
pure forward(value) { choose([], value, false) }
let stored = identity([])
print ${materialize(stored)}
print ${consume({inner: []})}
let selected = choose({inner: []}, {inner: [7]}, false)
print ${materialize(selected.inner)}
print ${materialize(forward([7]))}
