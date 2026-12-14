pure keep(value) { value }
let expected: Result[Int, Str] = Err("a")
print ${keep(Err(1)) == expected}
