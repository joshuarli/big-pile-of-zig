type Box = {value: UInt}
pure choose(value: Box = { let n = -1; {value: n} }) -> Int { value.value }
print ${choose()}
