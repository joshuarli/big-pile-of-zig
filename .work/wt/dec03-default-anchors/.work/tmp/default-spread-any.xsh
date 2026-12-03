pure f(a: Int = 1) -> Int { a }
let value: Any = 2
let options = {a: value}
let _ = f(...options)
