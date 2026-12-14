proc inner() [error] -> Result[Unit] {
  error.fail("boom")
}
inner()?
