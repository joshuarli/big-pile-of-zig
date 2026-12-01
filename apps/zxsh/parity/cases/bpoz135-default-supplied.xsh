pure invalid() -> Int { 1 / 0 }
pure choose(value = invalid()) -> Int { value }
print ${choose(9)}
