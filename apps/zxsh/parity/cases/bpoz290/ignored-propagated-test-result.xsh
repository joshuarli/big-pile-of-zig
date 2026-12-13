test ignored { |ctx|
  test.run_script(ctx, "exit 0")?
  assert ctx.name != ""
}
