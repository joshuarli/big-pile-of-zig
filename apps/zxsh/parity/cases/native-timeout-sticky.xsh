proc scoped() -> Result[Unit] {
  defer { while true { let local = 1 } }
  return Ok()
}
test deadline { |ctx|
  test.timeout(ctx, 30ms)
  let result = scoped()
  if let Err(failure) = result { print "caught timeout" } else { assert false }
}
