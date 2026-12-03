error Again = Failed(message: Str)
pure attempt() -> Result[Int, Again] { Err(Again.Failed(message: "again")) }

test expires_in_delay { |ctx|
  defer { print "cleanup" }
  test.timeout(ctx, 30ms)
  let result = retry [3s] { attempt()? }
  let _ = result
  print "resumed"
}

test sequel { |ctx|
  var tries = 0
  let result = retry [1ms] { tries += 1; attempt()? }
  assert result is Err(_)
  assert tries == 2
}
