type Box = {counts: Map[Int]}
var b: Box = {counts: {a: 1}}
b.counts = {c: 3}
print ${b.counts.get("c")?}
