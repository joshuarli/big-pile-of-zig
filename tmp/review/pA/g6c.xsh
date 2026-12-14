let a: Map[NonEmpty[Int]] = map.empty()
let b = a.push("x", 2)
print ${b["x"].len()}
