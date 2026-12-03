type Box = {value: UInt}
pure target(item: Box = {value: 1 - 2}) -> Int { item.value }
let handle: Pure = target
print ${handle.call().require(Int)?}
