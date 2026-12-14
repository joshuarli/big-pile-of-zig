proc inner() [error] -> Result[Unit] {
  Err(error.failure("boom"))
}
inner()?
