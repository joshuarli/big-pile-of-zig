pure f(a: Int = 1, b: Int = 2) -> Int { a + b }
let options = {a: "x", b: "y"}
let _ = f(...options)
