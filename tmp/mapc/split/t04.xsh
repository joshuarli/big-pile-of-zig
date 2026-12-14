test test_list_assignment_preserves_contextual_element_schema {
  var rows: List[ListAssignmentRow] = [{count: 1, children: [2]}]
  rows[0] = {count: 4, children: []}
  rows[0].children = []
  rows[0].children += [3]
  assert rows[0].count == 4
  assert rows[0].children == [3]
}

