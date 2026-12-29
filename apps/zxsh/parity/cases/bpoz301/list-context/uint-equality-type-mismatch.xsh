type Row = {items: List[UInt], stamp: Int}
var row: Row = {items: [1], stamp: 0}
let snapshot = row
row.items += [2]
assert row.items == [1, 2]
assert snapshot.items == [1]
print "basic"
