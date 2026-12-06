# `in` and `not in` on a list whose item type is still inferred fix it.
proc pick(values: List[List[Int]]) [error] -> Unit {
  var selected = []
  for value in values {
    if value not in selected {
      selected += [value]
    }
  }
  print (selected.len())
  var seen = []
  for value in [3, 1, 3] {
    if value in seen { print "again" } else { seen += [value] }
  }
}

pick([[1], [2], [1]])
