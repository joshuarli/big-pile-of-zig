test test_list_assignment_selector_and_rhs_observe_current_root {
  var values = [1, 2]
  values[if true {
    values = [10, 20]
    0
  } else { 1 }] += if true {
    values = [30, 40]
    3
  } else {
    0
  }
  assert values == [33, 40]
  var entries: Map[Int] = {}
  entries[if true {
    entries = entries.set("selected", 10).set("untouched", 20)
    "selected"
  } else { "never" }] += if true {
    entries = entries.set("selected", 30).set("untouched", 40)
    3
  } else {
    0
  }
  assert entries.get("selected")? == 33
  assert entries.get("untouched")? == 40
}

type ListAssignmentRow = {count: Int, children: List[Int]}

