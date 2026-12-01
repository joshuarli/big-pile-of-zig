error Trouble = Missing(reason: Str)
pure missing() -> Result[Int, Trouble] { Err(Trouble.Missing("bad")) }
let value = missing()
match value { Err(Trouble.Missing {reason}) => { print $reason }; else => { print "fallback" } }
