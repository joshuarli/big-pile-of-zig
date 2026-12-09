test separated { |ctx|
  let source = "cli main(...operands: List[Str]) [] { print ${operands.join(\",\")} }\n"
  let result = test.run_script(ctx, source, ["--", "--help", "-h", "last"], {}, b"", "rest.xsh")?
  assert result.success, result.stderr
  assert result.stdout == "--help,-h,last\n", result.stdout
}
