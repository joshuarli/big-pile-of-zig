test test_list_assignment_traverses_record_map_and_list_paths {
  let empty: Map[List[ListAssignmentRow]] = {}
  var root = {groups: empty.set("first", [{count: 1, children: [2, 3]}])}
  let alias = root
  root.groups["first"][0].count += 4
  root.groups["first"][0].children[1] *= 3
  root.groups["first"][0].children += [7]
  assert root.groups.get("first")?[0].count == 5
  assert root.groups.get("first")?[0].children == [2, 9, 7]
  assert alias.groups.get("first")?[0].count == 1
  assert alias.groups.get("first")?[0].children == [2, 3]
  var matrix = [[1, 2], [3, 4]]
  let earlier = matrix
  matrix[1][0] -= 2
  matrix[0] += matrix[0]
  assert matrix == [[1, 2, 1, 2], [1, 4]]
  assert earlier == [[1, 2], [3, 4]]
}

