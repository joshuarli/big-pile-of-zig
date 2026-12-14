var a: Map[Int] = {x: 1}
let c: Map[Int] = {...a}
a["x"] = 5
print ${c.get("x")?} ${a.get("x")?}
var l: List[Map[Int]] = [{x: 1}]
let m = l[0]
l[0] = {x: 2}
print ${m.get("x")?}
