test null_schema { |ctx|
  test.expect(ctx, "let raw: Any = null\nlet exact: Null = raw.require(Null)?\nassert exact == null\n", status: 0)?
  test.expect(ctx, "let raw: Any = null\nlet checked = raw.require(Null)\nlet exact: Null = checked?\nassert exact == null\n", status: 0)?
  test.expect(ctx, "let raw: Any = \"not null\"\ntest.error_kind(raw.require(Null), \"schema\")\n", status: 0)?
  test.expect(ctx, "let raw: Any = \"not null\"\nlet exact: Null = raw.require(Null)?\n", status: 3, stderr: ["schema check failed at $: expected Null, found Str"])?
  test.expect(ctx, "let raw: Any = null\nlet exact: Null = raw.require()?\nassert exact == null\n", status: 0)?
  test.expect(ctx, "let exact: Null = null\nassert exact == null\npure absent() -> Null { null }\nassert absent() == null\n", status: 0)?
}
