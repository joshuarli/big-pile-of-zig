var items: List[UInt] = [1]
items += match true { true => [2], false => [3] }
let expected: List[UInt] = [1,2]
assert items == expected
print "ok"
