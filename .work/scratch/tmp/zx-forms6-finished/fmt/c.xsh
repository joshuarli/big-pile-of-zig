pure join(a: Str, b: Str) -> Str { a + b }

let a = "x"
let b = "y"
let maybe: Result[Str] = Ok(a)
print join(a, b) (maybe?) (join(a, b)?)
