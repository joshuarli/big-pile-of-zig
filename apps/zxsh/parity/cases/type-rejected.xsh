type Point = {x: Int, y: Int}
let a = Point(1, 2)
let b = Point(z: 1)
let c = Point(x: 1, x: 2, y: 3)
type A = B
type B = A
type C = {x: C}
pure f(a: Int, b: Str) -> Int { a }
let y = f(b: "x")
