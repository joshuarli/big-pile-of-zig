error Problem = Failed(message: Str)
pure explicit() -> Result[Int] { return Ok(12).context("return") }
pure tail() -> Result[Int] { Ok(13).context("tail") }
pure failed() -> Result[Int] { return Err(error.failure("bad")).context("return") }
proc verify() [error] -> Result[Unit] {
  assert explicit() == Ok(12)
  assert tail() == Ok(13)
  if let Err(value) = failed() { assert value.message == "bad (return)" } else { assert false }
  let fresh = Ok(6).context("fresh")
  assert fresh == Ok(6)
  let plain = Ok(5)
  assert Ok(5) == plain
  let typed: Result[Int, Problem] = Ok(4)
  assert typed == Ok(4)
  assert Ok(4) == typed
  let seed: Result[Int] = Ok(3)
  let selected: Result[Int] = if let Ok(value) = seed { Ok(value).context("yes") } else { Err(error.failure("no")).context("no") }
  assert selected == Ok(3)
  let failed_seed: Result[Int] = Err(error.failure("seed"))
  let selected_failure: Result[Int] = if let Ok(value) = failed_seed { Ok(value).context("yes") } else { Err(error.failure("bad")).context("no") }
  if let Err(value) = selected_failure { assert value.message == "bad (no)" } else { assert false }
  let a: Result[Int] = Ok(7).context("top")
  assert a == Ok(7)
  let c: Result[Int] = if true { Ok(9).context("yes") } else { Err(error.failure("no"), cause: error.failure("inner")).context("no") }
  assert c == Ok(9)
  let d: Result[Int] = if false { Ok(9).context("yes") } else { Err(error.failure("no"), cause: error.failure("inner")).context("no") }
  if let Err(value) = d { assert value.message == "no (no)" } else { assert false }
  let e: Result[Int] = Ok(11).context("one").context("two")
  assert e == Ok(11)
  Ok()
}
proc main() [error] { verify()? }
