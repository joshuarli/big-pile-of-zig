test test_list_assignment_retains_specialized_record_storage {
  var rows = [ListAssignmentStats()]
  let alias = rows
  rows[0].code += 3
  rows[0].comments = 1
  assert rows[0].code == 3
  assert rows[0].comments == 1
  assert alias[0].code == 0
}

pure list_assignment_unit() -> Unit {
  var values = [1]
  values[0] = 2
}

pure list_assignment_empty_unit() -> Unit {}

