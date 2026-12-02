type Parts = {high: UInt, low: UInt}
let a: Parts = {high: 4, low: 1}
let b = {high: 4, low: 1}
assert a == b
assert b == a
assert a != {high: -1, low: 1}
print "same values"
