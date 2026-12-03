pure absent(a) -> Bool { match a { null => true, else => false } }
assert absent(null)
assert !absent(1)
assert !absent("text")
assert !absent([1])
assert !absent({k: 1})

pure optional_absent(a: Int?) -> Bool {
  match a { null => true, else => false }
}
assert optional_absent(null)
assert !optional_absent(3)
