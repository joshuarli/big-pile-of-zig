test test_existing_lvalue_failure_retains_rhs_root_effects { |ctx|
  let output = test.run_script(
    ctx,
    r"""
var row = {count: 7, untouched: 3}
defer { print $row.count $row.untouched }
row.count /= if true {
  row = {count: 8, untouched: 9}
  print "rhs"
  0
} else { 1 }
""",
  )?
  assert ! output.success
  assert "division" in output.stderr
  assert output.stdout == """rhs
8 9
"""
}

