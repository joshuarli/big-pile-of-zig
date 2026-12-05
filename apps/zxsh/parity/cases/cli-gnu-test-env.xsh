# Origin: tests/xsh/stdlib/cli_gnu.xsh, run_applet, at 2c92eebef
proc run_applet(ctx: TestContext, environment: Record) [error] -> Str {
  let output = test.run_script(ctx, r"""print ${env.get_or("GNU_TEST_NAME", "missing")?}""", [], environment)?
  output.stdout
}
test test_environment { |ctx|
  assert run_applet(ctx, {GNU_TEST_NAME: "passed"}) == "passed\n"
}
