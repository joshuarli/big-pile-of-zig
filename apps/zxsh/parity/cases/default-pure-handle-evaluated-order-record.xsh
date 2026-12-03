type Box = {value: UInt}
type SignedBox = {value: Int}
pure first() -> SignedBox { {value: -1} }
pure later(n: Int) -> Int { 1 / n }
pure take(item: Box = { let box = first(); box }, next: Int = later(0)) -> Int { next }
let handle: Pure = take
print ${handle.call().require(Int)?}
