pure ok(value) { Ok(value) }
pure unwrap(value) -> Result[Int] { ok(value)? }
assert unwrap(4)? == 4
pure consume(value) -> Result[Unit] { let _ = ok(value)?; Ok() }
consume(4)?
consume("kept")?
