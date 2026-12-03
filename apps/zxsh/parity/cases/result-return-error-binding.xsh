proc f() [error] -> Result[Int] { fail "oops" }
if let Err(error) = f() { assert error.message == "oops" } else { assert false }
let error = 4
assert error == 4
if let Ok(error) = Ok(5) { assert error == 5 } else { assert false }
