proc f() [] -> Result[Unit] { return error.fail("no") }
f()?
