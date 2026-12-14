test test_list_assignment_rejects_indexing_bounds_after_rhs { |ctx|
  for index in [-1, 2, 9223372036854775807] {
    let output = test.run_script(
      ctx,
      f"""
var values = [1, 2]
defer {{ print (json.encode(values)?) }}
values[{index}] = if true {{
  print "rhs"
  9
}} else {{ 0 }}
""",
    )?
    assert ! output.success
    assert "index-out-of-range" in output.stderr
    assert output.stdout == """rhs
[1,2]
"""
  }
}

