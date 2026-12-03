pure explicit(value: Int = if true { return 7 } else { 4 }) -> Int { value + 1 }
pure inferred(value = if true { return 7 } else { 4 }) -> Int { value + 1 }
print ${explicit()} ${inferred()} ${inferred(9)}
