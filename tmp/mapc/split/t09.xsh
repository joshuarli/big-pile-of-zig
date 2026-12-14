test test_list_assignment_evaluates_each_selector_and_rhs_once {
  let empty: Map[List[Int]] = {}
  var root = [empty.set("selected", [1, 2])]
  var seen = []
  root[if true {
    seen += ["outer"]
    0
  } else { 1 }][if true {
    seen += ["key"]
    "selected"
  } else { "never" }][if true {
    seen += ["inner"]
    0
  } else { 1 }] += if true {
    seen += ["rhs"]
    root[0]["selected"][1] = 40
    3
  } else {
    0
  }
  assert seen == ["outer", "key", "inner", "rhs"]
  assert root[0].get("selected")? == [4, 40]
}

