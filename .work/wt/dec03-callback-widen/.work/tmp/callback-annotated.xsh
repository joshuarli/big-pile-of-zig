proc fail() -> Result[Unit, Str] { Err("bad") }
proc attempt(callback) -> Result[Int] { callback(); 1 }
match attempt(fail) { Err(message) => print $message.message; Ok(_) => print "miss" }
