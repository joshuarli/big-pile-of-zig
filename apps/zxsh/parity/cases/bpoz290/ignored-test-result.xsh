test ignored { |ctx|
  test.expect(ctx, "exit 0", status: 0)
  assert ctx.name != ""
}
