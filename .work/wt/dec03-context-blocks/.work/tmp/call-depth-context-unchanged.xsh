test test_deep_recursion_inside_a_context_block_returns_promptly { |ctx|
  test.timeout(ctx, 3s)
  let output = test.expect(
    ctx,
    """proc climb(n: Int) [error] -> Result[Int] {
  if n > 0 {
    return Ok(climb(n - 1)? + 1)
  }
  fail "bottom reached" when n < 0
  Ok(0)
}

proc run_all() [error, io] {
  ctx "climbing" {
    print f"{climb(20000)?}"
    let _ = climb(-1)?
  }
}

run_all()
""",
    status: 3,
    stdout: ["20000\n"],
    stderr: ["bottom reached", "climbing"],
  )?
  let _ = output
}
