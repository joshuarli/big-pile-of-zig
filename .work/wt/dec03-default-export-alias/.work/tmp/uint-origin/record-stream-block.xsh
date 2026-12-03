type Box = {value: UInt}
const bad_box = {value: -1}
type SignedBox = {value: Int}
pure negative_box() -> SignedBox { {value: -1} }
stream take(n: Box = { let n = -1; {value: n} }) -> Stream[Int] { yield n.value }
let s = take()
print "ready"
for n in s { print $n }
