type Empty = {}
pure f(a: Int = 1) -> Int { a }
let options: Empty = {}
print ${f(...options)}
