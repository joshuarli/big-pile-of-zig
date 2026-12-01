pure choose(value = later()) -> Int { value }
pure later() -> Int { return missing }
print ${choose()}
