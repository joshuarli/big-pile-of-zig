test test_exact_name [error] { |ctx|
  test.eq(ctx.name, ctx.name)?
  return Ok()
}
