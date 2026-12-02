pure select(value) { value ?? Ok(7) }
let failure: Result[Int, Str] = Err("retained")
let present: Result[Int, Str]? = failure
let absent: Result[Int, Str]? = null
let outer_ok: Result[Result[Int, Str], Str] = Ok(failure)
let outer_err: Result[Result[Int, Str], Str] = Err("outer")
let default: Result[Int, Str] = Ok(7)
assert select(present) == failure
assert select(absent) == default
assert select(outer_ok) == failure
assert select(outer_err) == default
