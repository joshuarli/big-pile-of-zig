proc invalid() -> Result[Unit] {
  let value: Result[Int] = if true { Ok(1).context(7) } else { Err(error.failure("failure")).context("failed") }
  Ok()
}
