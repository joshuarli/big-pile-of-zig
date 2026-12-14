let a: Map[NonEmpty[Int]] = {x: [1]}
let b = a.push("x", 2)
print ${b["x"].len()}
