proc choose() [error] -> Result[Unit] {
  ctx "inner" { error.fail("base")? }
}
ctx "outer" { choose()? }
