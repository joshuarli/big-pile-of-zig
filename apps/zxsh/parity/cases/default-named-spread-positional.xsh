pure f(a: Int = 1, b: Int = 2) -> Int { a * 10 + b }
let options = {b: 4}
print ${f(...options, 3)}
