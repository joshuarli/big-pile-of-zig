error Problem = Bad(message: Str)
proc fail() -> Result[Unit, Problem] { Err(Problem.Bad(message: "bad")) }
proc initial() -> Result[Unit, Problem] {
  defer fail()
  Ok()
}
proc outward(err: Result[Unit, Problem]) -> Result[Unit, Problem] {
  defer { err? }
  Ok()
}
let caught = try { initial()? }
let decorated = caught.context("stage")
outward(decorated)?
