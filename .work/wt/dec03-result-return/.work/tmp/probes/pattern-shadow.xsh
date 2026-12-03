proc f() [error] -> Result[Int] { fail "oops" }
if let Err(path) = f() { assert path.message == "oops" }
