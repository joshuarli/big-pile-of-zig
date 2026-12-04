var m: Map[Str] = {a: "x"}
m["a"] += "y"
var l: Map[List[Int]] = {a: [1]}
l["a"] += [2]
var n: Map[Int] = {a: 7}
n["a"] *= 3
n["a"] /= 2
n["a"] %= 4
let size = l["a"].len()
print m["a"] $size n["a"]
