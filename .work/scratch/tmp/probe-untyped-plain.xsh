proc fail() [error] -> Result[Unit] { fail "bad" }
let caught = try { fail()? }
caught?
