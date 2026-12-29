test test_persistent_child { |ctx|
  let result = run.text $ctx.xsh_bin p"child.xsh"
  assert result == ""
}
