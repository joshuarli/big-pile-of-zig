var name = "first"
var original: Map[Int] = {one: 1}
proc change() [io] -> Int {
  name = "changed"
  original["one"] = 9
  return 2
}
let result = {...original, [name]: change()}
assert result.get("one")? == 1
assert result.get("first")? == 2
assert original.get("one")? == 9
print "ok"
