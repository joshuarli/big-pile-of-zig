type Box = {value: UInt}
const bad_box = {value: -1}
type SignedBox = {value: Int}
pure negative_box() -> SignedBox { {value: -1} }
pure take(n: Box = bad_box) -> Int { n.value }
print ${take()}
