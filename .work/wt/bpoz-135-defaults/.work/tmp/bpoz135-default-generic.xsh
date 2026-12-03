pure identity(value) { value }
pure choose(value = identity(7)) -> Int { value }
print ${choose()} ${choose(9)}
