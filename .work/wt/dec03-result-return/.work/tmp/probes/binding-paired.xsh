proc f() [error] -> Result[Int] { fail "oops" }
if let Err(error) = f() { assert error.message == "oops" } else { assert false }
