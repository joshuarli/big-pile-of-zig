error Trouble = Missing(reason: Str)
pure missing() -> Result[Int, Trouble] { Err(Trouble.Missing("bad")) }
let value = missing()
match value { Ok(x) => { print $x }; Err(Trouble.Missing {reason, reason: other}) => { print $reason } }
