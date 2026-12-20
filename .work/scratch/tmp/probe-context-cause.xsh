error Problem = Bad(message: Str)
error Outer = Failed(message: Str)
proc fail() -> Result[Unit, Problem] { Err(Problem.Bad(message: "bad")) }
let caught = try { fail()? }
let caused = match caught {
  Err(problem) => Err(Outer.Failed(message: "outer"), cause: problem).context("stage")
  Ok(_) => Err(Outer.Failed(message: "impossible"))
}
caused?
