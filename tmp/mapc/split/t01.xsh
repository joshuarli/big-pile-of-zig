test test_list_element_assignment_and_aliases {
  var values = [1, 2, 3]
  let alias = values
  values[1] = 8
  values[2] += 4
  assert values == [1, 8, 7]
  assert alias == [1, 2, 3]
}

