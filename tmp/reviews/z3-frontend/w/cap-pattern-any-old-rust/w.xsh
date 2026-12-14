enum E { A, B }
pure decode(value: Any) -> Bool { match value { A => true, else => false } }
assert !decode(3)
print "ok"
