let a: Map[NonEmpty[Int]] = {x: [1]}
let b = a.push("x", 2)
let v = b.get("x")?
print ${v.len()}
