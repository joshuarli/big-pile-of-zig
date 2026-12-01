error Trouble = Missing(reason: Str)
pure missing() -> Result[Int, Trouble] { Err(Trouble.Missing("bad")) }
let value = missing()
let result = match value { Err(Trouble.Missing {reason, reason: other}) => reason; else => "fallback" }
print $result
