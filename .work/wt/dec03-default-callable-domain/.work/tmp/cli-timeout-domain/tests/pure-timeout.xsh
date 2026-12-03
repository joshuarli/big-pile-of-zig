pure update(ctx: TestContext) -> Unit {
  test.timeout(ctx, 1s)
}
test test_modifies_deadline_from_pure { |ctx|
  update(ctx)
}
