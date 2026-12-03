test item_diagnostics { |ctx|
  test.expect(ctx, "let item = .\n", status: 2, stderr: ["check.stream-item", "valid only in a one-parameter callback block"])?
  test.expect(ctx, "let total = [1, 2] |> map { |x| x + . }\n", status: 2, stderr: ["check.stream-item", "write `x` instead of `.`"])?
  test.expect(ctx, "let total = [1, 2] |> map { |_| . }\n", status: 2, stderr: ["check.stream-item", "discards its parameter"])?
  test.expect(ctx, "let total = [1, 2] |> count { |x| . }\n", status: 2, stderr: ["check.stream-item", "write `x` instead of `.`"])?
  test.expect(ctx, "let value = \"x\".parse_int() ?? { 0 }\n", status: 2, stderr: ["check.fallback-block-params"])?
  test.expect(ctx, "let value: Int? = null\nlet result = value ?? { 0 }\n", status: 2, stderr: ["check.fallback-block-result", "check.fallback-block-params"])?
  test.expect(ctx, "let result = {a: 1} |> count()\n", status: 2, stderr: ["check.stream-input"])?
}
