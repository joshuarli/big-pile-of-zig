test test_list_assignment_failed_arithmetic_keeps_ancestors { |ctx|
  let output = test.run_script(
    ctx,
    r"""
var rows = [{count: 7, untouched: [3]}]
let alias = rows
defer { print (json.encode(rows)?) (json.encode(alias)?) }
rows[0].count /= if true {
  rows[0].untouched = [9]
  print "rhs"
  0
} else { 1 }
""",
  )?
  assert ! output.success
  assert "division" in output.stderr
  assert output.stdout == """rhs
[{"count":7,"untouched":[9]}] [{"count":7,"untouched":[3]}]
"""
}

