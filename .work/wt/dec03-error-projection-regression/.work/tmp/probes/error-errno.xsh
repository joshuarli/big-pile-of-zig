error E = A(errno: Int, message: Str) | B(value: Int)
let a = E.A(7, "hello")
let b = E.B(1)
print ${a.message} ${a.errno ?? 0} ${b.message} ${b.errno ?? 0}
