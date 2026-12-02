let two: UInt = 2
pure previous(value) { value - 1 }
pure from_three(value) { 3 - value }
pure from_unsigned(value) { two - value }
pure reduce_fraction(value) { value - 1.25 }
pure reduce_duration(value) { value - 2s }
assert previous(4) == 3
assert previous(two) == 1
assert from_three(two) == 1
assert from_unsigned(3) == -1
assert reduce_fraction(3.5) == 2.25
assert reduce_duration(6s) == 4s
print "subtracted"
