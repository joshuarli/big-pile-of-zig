type Box = {value: UInt}
type SignedBox = {value: Int}
pure first() -> SignedBox { {value: -1} }
proc second() [io] -> Int { print "second"; 2 }
proc take(item: Box = { let box = first(); box }, n: Int = second()) [io] -> Int { n }
print ${take()}
