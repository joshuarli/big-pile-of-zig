pure keep(value) { value }
let expected: Result[Str?, Str] = Ok(null)
print ${keep(Err("a")) == expected}
