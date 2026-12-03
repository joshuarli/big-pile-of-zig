error Trouble = Missing(reason: Str)
pure missing() -> Result[Int, Trouble] { Err(Trouble.Missing("bad")) }
let value: Str? = null
let result = missing()
match result { Ok(x) => { assert value != null }; Err(Trouble.Missing {reason}) => { let text: Str = value; print $text } }
