test test_expect_mismatch { |ctx|
  test.expect(ctx, "print \"actual\"\n", status: 0, stdout: ["wanted"])?
}
