pure keep(value) { value }
let nested: List[List[Str]] = keep(value: [["a"],["b"]])
print ${nested[0][0]}
