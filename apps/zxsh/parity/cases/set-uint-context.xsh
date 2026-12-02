let unsigned: Set[UInt] = set.from([3, 4, 3])
let zero: Set[UInt] = set.from([])
assert unsigned == unsigned
assert zero == zero
let member: UInt = 3
assert member in unsigned and 4 in unsigned
assert -1 not in unsigned and 3 not in zero
