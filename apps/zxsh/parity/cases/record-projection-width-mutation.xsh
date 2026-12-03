type Wide = {a: Int, z: Bool}
type Visible = {z: Bool}
let wide = Wide(7, true)
var visible: Visible = wide
let alias = visible
visible.z = false
assert alias.z
assert ! visible.z
let from_old: Int = alias.get("a")?.require()?
let from_new: Int = visible.get("a")?.require()?
assert from_old == 7
assert from_new == 7
print "ok"
