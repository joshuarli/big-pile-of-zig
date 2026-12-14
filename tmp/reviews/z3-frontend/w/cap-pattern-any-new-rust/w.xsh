enum E { A, B(Int) }
pure decode(value: Any) -> Bool { match value { B => true, else => false } }
assert !decode(3)
print "ok"
