type Row = {items: List[UInt], stamp: Int}
var row: Row = {items:[1], stamp:0}
let ints: List[Int] = [2]
row.items += if true { ints } else { [3] }
print "end"
