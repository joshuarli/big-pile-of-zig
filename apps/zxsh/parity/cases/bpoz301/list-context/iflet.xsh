type Row = {items: List[UInt], stamp: Int}
var row: Row = {items:[1], stamp:0}
let value: Result[Int] = Ok(2)
row.items += if let Ok(n) = value { [n] } else { [4] }
let expected: List[UInt] = [1,2]
assert row.items == expected
print "ok"
