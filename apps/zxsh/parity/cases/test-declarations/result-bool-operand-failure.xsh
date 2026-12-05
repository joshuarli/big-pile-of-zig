error Trouble = Missing(name: Str)
let no: Result[Bool, Trouble] = Ok(false)
let bad: Result[Bool, Trouble] = Err(Trouble.Missing(name: "bad"))
if no or bad { print "unreachable" }
