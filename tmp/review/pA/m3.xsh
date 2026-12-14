pure make(input: Map[Int] = {a: 1}) -> Map[Int] { input }
print ${make().get("a")?}
var m: Map[Int] = {a: 1}
m = {b: "x"}
print "after"
