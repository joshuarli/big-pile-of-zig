type Row = {items: List[UInt], stamp: Int}
var row: Row = {items: [1, 2], stamp: 0}
let snapshot = row.items
row.items += row.items
let expected: List[UInt] = [1, 2, 1, 2]
let before: List[UInt] = [1, 2]
assert row.items == expected
assert snapshot == before
print "alias"
