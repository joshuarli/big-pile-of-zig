test test_invalid { |ctx|
  let _ = test.run_xsh(ctx, "", script_args: [p"path"])?
}
