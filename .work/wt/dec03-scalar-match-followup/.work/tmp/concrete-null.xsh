pure absent(a: Int) -> Bool { match a { null => true, else => false } }
assert !absent(1)
