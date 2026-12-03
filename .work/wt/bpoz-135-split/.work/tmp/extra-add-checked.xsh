pure add(value) { value + 1 }
pure use(x: Int) -> Int { add(x) }
print ${use(3)}
