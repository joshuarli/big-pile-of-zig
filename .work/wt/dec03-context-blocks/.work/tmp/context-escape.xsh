proc choose() [error] -> Result[Unit] {
  ctx "inner" { return error.fail("stored") }
}
ctx "outer" { choose()? }
