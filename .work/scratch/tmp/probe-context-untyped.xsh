proc fail() [error] -> Result[Unit] { fail "bad" }
let caught = try { fail()? }
let decorated = caught.context("stage")
decorated?
