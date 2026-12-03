test heterogeneous {
  var seen = []
  seen += ["x"]
  seen += [1]
  assert seen.len() == 2
}
