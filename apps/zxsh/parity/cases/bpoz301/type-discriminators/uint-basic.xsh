type Row = {items: List[UInt], stamp: Int}
var row: Row = {items: [1], stamp: 0}
let snapshot = row
row.items += [2]
let expected: List[UInt] = [1, 2]
let before: List[UInt] = [1]
assert row.items == expected
assert snapshot.items == before
print "basic"
