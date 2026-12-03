test loop_expires { |ctx|
  test.timeout(ctx, 30ms)
  var n = 0
  while true { n += 1 }
}
test nested_expires { |ctx|
  test.timeout(ctx, 100ms)
  let _ = test.run_script(ctx, """
run sh -c "sleep 30"
""")?
}
test command_expires { |ctx|
  test.timeout(ctx, 100ms)
  run sh -c "sleep 30"
}
test zero_expires { |ctx|
  test.timeout(ctx, 0ms)
  var n = 0
  while true { n += 1 }
}
test finishes { |ctx|
  test.timeout(ctx, 1s)
  assert true
}
pure spin(x: Int) -> Int {
  var n = x
  while true { n += 1 }
  n
}
test worker_expires { |ctx|
  test.timeout(ctx, 30ms)
  let values = [1, 2] |> par-map(jobs: 2) { |n| spin(n) }
  assert values.len() == 2
}
