error Problem = Bad(message: Str)
proc fail() -> Result[Unit, Problem] { Err(Problem.Bad(message: "bad")) }
let caught = try { fail()? }
let decorated = caught.context("stage")
decorated?
