error Trouble = Bad(text: Str)
proc work() [error] -> Result[Int, Trouble] { defer { error.fail("cleanup") }; return Err(Trouble.Bad("primary")) }
match work() { Ok(v) => print $v; Err(Trouble.Bad {text}) => print $text }
