}

}

}

type ListAssignmentRow = {count: Int, children: List[Int]}

}

}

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

values[0] = 2
""",
    """var values = [1]
values["first"] = 2
""",
    """var values = [1]
values[0] = "two"
""",
    """var text = "abc"
text[0] = "z"
""",
    """var data = b"abc"
data[0] = 0
""",
    """[1, 2][0] = 3
""",
    """var values = [1]
values[0..1] = [2]
""",
  ] {
    let output = test.run_script(ctx, source)?
    assert ! output.success
    assert "err[" in output.stderr
  }
}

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

}

error AssignmentError = Failed(code: Int)
pure failed() -> Result[Int, AssignmentError] {
  return Err(AssignmentError.Failed(code: 7))
}
proc update() [io, error] -> Result[Int, AssignmentError] {
  var rows = [{count: 1}]
  defer { print ${rows[0].count} }
  rows[-1].count = if true {
    rows[0].count = 9
    failed()?
  } else { 0 }
  return 0
}
proc main() [io, error] {
  match update() {
    Ok(_) => print "unexpected"
    Err(AssignmentError.Failed {code}) => print $code
  }
}
""",
  )?
  let {success: succeeded, stderr: failure_details, ..} = output
  assert succeeded, failure_details
  assert output.stdout == """9
7
"""
}

type ListAssignmentStats = {blanks: Int = 0, code: Int = 0, comments: Int = 0}

}

pure list_assignment_unit() -> Unit {
  var values = [1]
  values[0] = 2
}

pure list_assignment_empty_unit() -> Unit {}

}

}

}
test test_compound_assignment_reads_its_target_after_the_right_side {
  # `x += e` evaluates `e` and then reads `x`, so a right side that assigns
  # `x` is combined with the new value. `x = x + e` reads `x` first and
  # keeps the old one.
  var total = 1
  total += if true {
    total = 10
    5
  } else {
    0
  }
  assert total == 15
  var spelled = 1
  spelled = spelled + (if true {
    spelled = 10
    5
  } else {
    0
  })
  assert spelled == 6

  var names = ["old"]
  names += if true {
    names = ["new"]
    ["added"]
  } else {
    []
  }
  assert names == ["new", "added"]
  var pushed = ["old"]
  pushed = pushed.push(
    if true {
      pushed = ["new"]
      "added"
    } else {
      ""
    },
  )
  assert pushed == ["old", "added"]

  var rows = [1, 2]
  rows[0] += if true {
    rows = [10, 20]
    5
  } else {
    0
  }
  assert rows == [15, 20]
