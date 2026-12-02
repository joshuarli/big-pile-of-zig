pure less(a, b) { a < b }
pure between(value, low, high) { low <= value and value <= high }
pure positive(value) { value > 0 }
let two: UInt = 2
let one: UInt = 1
assert less(1, 2)
assert less("a", "b")
assert !less(2.5, 1.5)
assert less(1s, 2s)
assert less(one, two)
assert between(2.5, 1.0, 3.0)
assert positive(1)
print "ordered"
