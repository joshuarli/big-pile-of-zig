pure f(a: Int = 1) -> Int { a }
let first = {a: 2}
let second = {a: 3}
let _ = f(...first, ...second)
