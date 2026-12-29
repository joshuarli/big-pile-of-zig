test test_uncovered_child { |ctx|
  let _ = test.expect(ctx, "assert true", status: 0)
  assert true
}
