type Row = {items: List[UInt], stamp: Int}
var row: Row = {items:[1], stamp:0}
row.items += match true { true => [2,3], false => [4] }
let expected: List[UInt] = [1,2,3]
assert row.items == expected
print "ok"
