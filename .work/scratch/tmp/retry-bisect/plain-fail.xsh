proc fail() -> Result[Unit] { error.fail("x") }
let _ = retry [0ms, 0ms] {
  fail()?
}?
