pure select(value = later()) -> Int { value }
pure later() -> Int { 4 }
print ${select()} ${select(9)}
