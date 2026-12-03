type Box = {value: UInt}
proc choose(value = if true { return {value: -1} } else { 4 }) -> Box { {value: 1} }
print ${choose().value}
