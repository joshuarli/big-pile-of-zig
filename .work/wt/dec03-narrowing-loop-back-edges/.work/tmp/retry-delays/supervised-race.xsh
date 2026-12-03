error Again = Failed(message: Str)
pure attempt(n: Int) -> Result[Int, Again] {
  if n == 1 { return Err(Again.Failed(message: "again")) }
  Ok(n)
}

test expires_in_delay { |ctx|
  test.timeout(ctx, 5ms)
  var tries = 0
  let result = retry [3s] { tries += 1; attempt(tries)? }
  let value = result ?? 0
  assert value == 2
}

test sequel { |ctx|
  var tries = 0
  let result = retry [1ms] { tries += 1; attempt(tries)? }
  assert tries == 2
}
