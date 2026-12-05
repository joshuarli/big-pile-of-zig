let no: Result[Bool, Str] = Ok(false)
let bad: Result[Bool, Str] = Err("broken")
let yes: Result[Bool, Str] = Ok(true)
var hit = false
if (no and bad) or yes { hit = true }
assert hit
