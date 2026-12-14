test test_a {
  var values: Map[Int] = {s: 1}
  values["s"] += 3
  assert values["s"] == 4
}
