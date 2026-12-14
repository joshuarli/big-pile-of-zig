test test_existing_lvalue_observes_current_root_after_rhs {
  var row = {count: 1, untouched: 2}
  row.count += if true {
    row = {count: 10, untouched: 20}
    3
  } else {
    0
  }
  assert row == {count: 13, untouched: 20}
  let empty: Map[Int] = {}
  var values = empty.set("selected", 1).set("untouched", 2)
  values["selected"] += if true {
    values = values.set("selected", 30).set("untouched", 40)
    3
  } else {
    0
  }
  assert values.get("selected")? == 33
  assert values.get("untouched")? == 40
}

