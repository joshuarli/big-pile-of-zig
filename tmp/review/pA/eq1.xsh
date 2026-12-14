pure keep(value) { value }
let expected: Result[Int, Str] = Err("a")
print ${keep(Err("a")) == expected} ${keep(Ok(1)) == expected}
