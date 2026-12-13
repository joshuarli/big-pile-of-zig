test test_expect_mismatch { |ctx|
  test.expect(ctx, "print \"hello\"\neprint \"bye\"\n", status: 2, stdout: ["a\nb", "say \"hi\""], stderr: ["x"])?
}
