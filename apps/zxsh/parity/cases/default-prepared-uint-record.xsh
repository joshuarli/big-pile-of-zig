type Box = {value: UInt}
pure choose(value: Box = {value: 1 - 2}) -> Int { value.value }
print ${choose()}
