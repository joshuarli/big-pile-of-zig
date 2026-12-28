type Row = {items: List[UInt], stamp: Int}
var row: Row = {items:[1], stamp:0}
row.items += { row.stamp = 9; [2,3] }
let expected: List[UInt] = [1,2,3]
assert row.items == expected and row.stamp == 9
print "ok"
