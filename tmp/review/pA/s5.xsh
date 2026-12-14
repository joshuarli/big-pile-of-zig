let a: Map[Int] = {x: 1, y: 2}
let b: Map[Int] = {y: 20, z: 30}
let c: Map[Int] = {...a, ...b, x: 100, ["w"]: 5}
for {key, value} in c { print $key $value }
let d: Map[Int] = {...b, ...a}
print ${d.get("y")?}
let e = {["k"]: 1, ...a, k: 9}
print ${e.get("k")?} ${e.len()}
