test test_default_parameters_require_anchors_and_keep_parameter_scope { |ctx|
  for source in [
    """pure choose(value = null) -> Int { 1 }
""",
    """pure choose(value = []) -> Int { 1 }
""",
    """pure choose(value = {}) -> Int { 1 }
""",
    """pure choose(value = map.empty()) -> Int { 1 }
""",
    """pure choose(left: Int = 1, right = left) -> Int { right }
""",
    """pure choose(...values = [1]) -> Int { 1 }
""",
  ] {
    let output = test.run_script(ctx, source)?
    assert ! output.success, output.stdout
  }
  let output = test.expect(
    ctx,
    r"""pure choose(value) -> Int { 1 }
print ${choose(1)} ${choose("text")}
""",
    status: 0,
  )?
  assert output.stdout == "1 1\n"
}

