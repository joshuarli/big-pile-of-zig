test test_default_parameters_keep_explicit_anchors_across_declaration_cycles { |ctx|
  let output = test.expect(
    ctx,
    r"""pure first(value = second(3)) -> Int { value }
pure second(value: Int = first(4)) -> Int { value }
print ${first()} ${second()}
""",
    status: 0,
  )?
  assert output.stdout == """3 4
"""
  let rejected = test.run_script(
    ctx,
    r"""pure first(value = second()) { value }
pure second(value = first()) { value }
""",
  )?
  assert ! rejected.success, rejected.stdout
}
