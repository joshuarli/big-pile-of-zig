proc combine(a: Int, b: Int) -> Int { a * 10 + b }
let value: Proc = combine
let items = [1, 2]
let _ = value.call(b: 2, a: 1)
