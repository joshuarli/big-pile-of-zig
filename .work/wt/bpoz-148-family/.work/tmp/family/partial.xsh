error Trouble = Missing(reason: Str, code: Int)
pure missing() -> Result[Int, Trouble] { Err(Trouble.Missing("bad", 2)) }
let value = missing()
let result = match value { Err(Trouble.Missing {reason}) => reason; else => "fallback" }
print $result
