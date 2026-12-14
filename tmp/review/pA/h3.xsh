pure keep(value) { value }
type Input = {x: Str?}
let absent: Input = {x: null}
let expected: Result[Int, Str] = Err("")
pure f(value) -> Result[Int, Str] { keep(Err(value.x)) }
print ${f(absent) == expected}
