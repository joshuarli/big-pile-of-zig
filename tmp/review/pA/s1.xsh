let a: Map[Int] = {x: 1, y: 2}
let b: Map[Int] = {y: 20, z: 30}
let c = {...a, ...b, x: 100}
print ${c.keys().join(separator: ",")}
print ${c.get("x")?} ${c.get("y")?} ${c.get("z")?}
let d = {...b, ...a}
print ${d.get("y")?}
