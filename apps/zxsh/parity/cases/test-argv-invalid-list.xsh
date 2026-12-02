test test_invalid { |ctx|
  let values = [5]
  let _ = test.run_script(ctx, "", args: values)?
}
