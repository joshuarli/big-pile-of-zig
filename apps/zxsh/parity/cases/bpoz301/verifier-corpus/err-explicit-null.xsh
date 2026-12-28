let e: Result[Null] = Err(error.failure("x"))
let a = e ?? null
print ${a == null}
