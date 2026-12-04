const original: Map[Int] = {["a"]: 1, b: 2, ["a"]: 3}
const updated: Map[Int] = {...original, b: 4}
var copy = updated
copy["a"] = 9
copy["new"] = 8
assert original.get("a")? == 3
assert original.get("b")? == 2
assert updated.get("b")? == 4
assert updated.get("a")? == 3
assert copy.get("a")? == 9
assert copy.get("new")? == 8
