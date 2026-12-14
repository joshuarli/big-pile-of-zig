test test_map_index_assignment_keeps_value_semantics_and_key_checks {
  var counts: Map[Int] = {}
  counts["a"] = 1
  let snapshot = counts
  counts["a"] = (counts.get("a") ?? 0) + 1
  counts["b"] = (counts.get("b") ?? 0) + 1
  assert counts.len() == 2
  assert counts["a"] == 2
  assert counts["b"] == 1
  assert snapshot.len() == 1
  assert snapshot["a"] == 1
  var numbers: Map[Int, Int] = {}
  numbers[1] = 10
  numbers[2] = numbers[1] + 1
  numbers[1] += 5
  assert numbers[1] == 15
  assert numbers[2] == 11
  var items = [1, 2, 3]
  let before = items
  items[1] = items[0] + items[2]
  assert items == [1, 4, 3]
  assert before == [1, 2, 3]
}
