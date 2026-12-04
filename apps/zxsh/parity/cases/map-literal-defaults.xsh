pure standard(input: Map[List[Int]] = {empty: [], ["numbers"]: [1, 2]}) -> Map[List[Int]] { input }
pure spread(input = {["first"]: 1, ...{second: 2}}) -> Map[Int] { input }
type Defaults = {counts: Map[Int] = {fixed: 1, ["other"]: 2}}
let first = standard()
var second = standard()
second["numbers"] = [9]
assert first.get("numbers")? == [1, 2]
assert second.get("numbers")? == [9]
assert spread().get("second")? == 2
let earlier = Defaults()
var changed = Defaults()
changed.counts = changed.counts.set("fixed", 9)
assert earlier.counts.get("fixed")? == 1
assert changed.counts.get("fixed")? == 9
print "ok"
