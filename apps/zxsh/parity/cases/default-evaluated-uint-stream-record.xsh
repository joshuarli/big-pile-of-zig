type Box = {value: UInt}
type SignedBox = {value: Int}
pure first() -> SignedBox { {value: -1} }
proc second() [io] -> Int { print "second"; 2 }
stream take(item: Box = { let box = first(); box }, n: Int = second()) [io] -> Stream[Int] { yield n }
let rows = take()
print "ready"
for n in rows { print $n }
