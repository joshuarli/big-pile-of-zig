let a: Map[NonEmpty[Int]] = map.empty()
let b = a.set("x", [2])
print ${b["x"].len()}
