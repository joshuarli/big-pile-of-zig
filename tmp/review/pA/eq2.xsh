pure keep(value) { value }
let expected: Result[Int] = Err(error.failure("a"))
print ${keep(Err("a")) == expected}
