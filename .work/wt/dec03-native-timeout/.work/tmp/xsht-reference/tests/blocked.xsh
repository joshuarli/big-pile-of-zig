test blocking_read { |ctx|
  test.timeout(ctx, 50ms)
  let _ = p"blocked.fifo".read_text()?
}
