let a: Map[NonEmpty[Int]] = {x: [1]}
let v: NonEmpty[Int] = [5]
let b = a.set("y", v)
print ${b.len()}
