enum E { A, B }
pure decode(value: Any) -> Bool { match value { A => true, else => false } }
assert !decode(3)
assert decode(A)
assert !decode(B)
print "ok"
