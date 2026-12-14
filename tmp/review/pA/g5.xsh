let a: Map[Int] = {x: 1, y: 2}
let b: Map[Int] = {y: 20, z: 30}
let c = a.merge(b)
print ${c.get("y")?} ${c.len()} ${a.get("y")?}
