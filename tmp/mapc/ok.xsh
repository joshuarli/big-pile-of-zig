var values: Map[Int] = {a: 1}
values["a"] += 2
values["a"] -= 1
print values["a"]
type Box = {x: Int}
var boxes: Map[Box] = {b: Box(x: 1)}
boxes["b"].x = 5
print boxes["b"].x
