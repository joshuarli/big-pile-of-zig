pure keep(value) { value }
type Input = {x: Str?}
let absent: Input = {x: null}
let expected: Result[Int, Str] = Err("")
let r = keep(Err(absent.x))
let n = r ?? 5
print $n
