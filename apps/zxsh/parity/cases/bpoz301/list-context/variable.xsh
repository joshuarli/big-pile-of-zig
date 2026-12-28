type Row = {items: List[UInt], stamp: Int}
var row: Row = {items:[1], stamp:0}
let ints: List[Int] = [2, 3]
row.items += ints
print "end"
