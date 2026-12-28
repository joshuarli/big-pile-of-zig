var ints: List[UInt] = [1]
ints += if true { [2,3] } else { [4] }
let expected: List[UInt] = [1,2,3]
assert ints == expected
print "ok"
