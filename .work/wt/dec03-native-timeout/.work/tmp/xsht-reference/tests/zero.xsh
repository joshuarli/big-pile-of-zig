test disabled { |ctx|
  test.timeout(ctx, 0ms)
  var n = 0
  while n < 100 { n += 1 }
  assert n == 100
}
