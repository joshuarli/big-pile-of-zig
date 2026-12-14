proc fixture(ctx: TestContext) [fs, error] -> Result[Path] {
  test.temp_file(ctx, name: "note", contents: b"hello")
}
test helpers_return_values { |ctx|
  let file = fixture(ctx)?
  assert file.read_text()? == "hello"
  let result = test.expect(ctx, "print hi", status: 0)
  let output = result?
  assert output.stdout == "hi\n"
  let _ = test.run_script(ctx, "exit 0")?
  let bad = test.expect(ctx, "exit 1", status: 0)
  test.error_kind(bad, "AssertionError.Failed")
}

test propagated_expectation_is_recoverable { |ctx|
  let attempt = try {
    test.expect(ctx, "exit 1", status: 0)?
    "reached"
  }
  test.error_kind(attempt, "AssertionError.Failed")
}
