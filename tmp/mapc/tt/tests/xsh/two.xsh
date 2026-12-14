test test_a {
  let empty: Map[Int] = {}
  var values = empty.set("s", 1)
  values["s"] += 3
  assert values.get("s")? == 4
}
