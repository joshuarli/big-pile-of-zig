pure absent(a) -> Bool { let answer = match a { null => true, else => false }; let _: Int = a; answer }
assert !absent(4)
