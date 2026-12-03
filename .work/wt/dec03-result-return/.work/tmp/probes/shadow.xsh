proc f() [error] -> Result[Int] { Err("oops") }
if let Err(error) = f() { print error.message }
