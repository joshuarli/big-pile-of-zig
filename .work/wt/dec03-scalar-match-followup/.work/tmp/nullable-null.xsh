pure absent(a: Int?) -> Bool { match a { null => true, 1 => false, else => false } }
assert absent(null)
assert !absent(1)
