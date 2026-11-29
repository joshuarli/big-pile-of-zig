pure initial() -> Int { 4 }
pure choose(value: Int = initial()) -> Int { value }
print choose()
print choose(9)
