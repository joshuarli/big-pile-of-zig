test test_list_assignment_propagates_original_result_before_commit { |ctx|
  let output = test.run_script(
    ctx,
    r"""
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

